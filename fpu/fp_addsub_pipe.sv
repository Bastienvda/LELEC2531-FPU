// =============================================================
// fp_addsub_pipe.sv - Additionneur/soustracteur flottant IEEE-754 (32 bits),
//                     version PIPELINEE en 3 etages
// LELEC2531 - Projet P3 FPU
//
// Meme calcul, bit pour bit, que fp_addsub.sv (version combinatoire) :
// memes etapes, memes expressions. La seule difference : deux rangees de
// registres (R1 et R2) coupent le calcul en 3 etages. Chaque etage tient
// dans un cycle de 20 ns : plus besoin de contrainte multicycle, et un
// nouveau calcul peut entrer a CHAQUE cycle.
//
//   a, b, sub, ftz ─► [ ETAGE 1 ] ─► R1 ─► [ ETAGE 2 ] ─► R2 ─► [ ETAGE 3 ] ─► result, flags
//                     decomposition       addition /          normalisation,
//                     + alignement        soustraction +      arrondi, cas speciaux,
//                     (etapes 1-2)        zeros de tete       choix de la sortie
//                                         (etape 3, debut 4)  (fin 4, etapes 5-6-7)
//
// Regle d'or : tout ce dont un etage aura besoin plus tard voyage avec le
// calcul dans R1 puis R2 (cas speciaux detectes a l'etage 1, signes
// d'origine, ftz...). Chaque calcul emporte ainsi sa propre configuration :
// deux calculs successifs ne se melangent jamais.
//
// Le bit "valid" avance avec le calcul : valid_out passe a 1 deux fronts
// apres valid_in, quand le resultat de CE calcul est present en sortie.
// L'etage 3 est combinatoire : son resultat est capture par le registre de
// sortie de fpu_top (out_reg), qui joue le role du 3e registre.
//
// Seuls les bits valid ont une remise a zero : les donnees n'ont pas
// besoin d'etre initialisees, elles ne sont utilisees que si valid = 1.
// =============================================================

module fp_addsub_pipe (
    input  logic        clk,       // horloge
    input  logic        reset,     // remise a zero (synchrone, active a 1)
    input  logic        valid_in,  // 1 = un calcul entre dans le pipeline ce cycle-ci
    input  logic [31:0] a,         // operande A (IEEE-754 simple precision)
    input  logic [31:0] b,         // operande B
    input  logic        sub,       // 0 = A + B, 1 = A - B
    input  logic        ftz,       // 1 = flush-to-zero, 0 = denormalises IEEE
    output logic        valid_out, // 1 = result et flags sont ceux d'un calcul
    output logic        busy,      // 1 = au moins un calcul dans R1 ou R2
    output logic [31:0] result,    // resultat
    output logic [3:0]  flags      // {invalid, overflow, underflow, inexact}
);

    // =========================================================
    // ETAGE 1 : decomposition + alignement (etapes 1 et 2 de fp_addsub)
    // =========================================================

    // ---------- Etape 1 : decomposition (unpack) ----------
    logic        sign_a, sign_b;
    logic [7:0]  exp_a,  exp_b;
    logic [22:0] frac_a, frac_b;
    logic [23:0] mant_a, mant_b;   // bit implicite + 23 bits
    logic [7:0]  eexp_a, eexp_b;   // exposant effectif

    assign sign_a = a[31];
    assign exp_a  = a[30:23];
    assign frac_a = a[22:0];

    assign sign_b = b[31] ^ sub;   // A - B = A + (-B)
    assign exp_b  = b[30:23];
    assign frac_b = b[22:0];

    assign mant_a = (exp_a != 8'd0) ? {1'b1, frac_a} : (ftz ? 24'd0 : {1'b0, frac_a});
    assign mant_b = (exp_b != 8'd0) ? {1'b1, frac_b} : (ftz ? 24'd0 : {1'b0, frac_b});
    assign eexp_a = (exp_a == 8'd0) ? 8'd1 : exp_a;
    assign eexp_b = (exp_b == 8'd0) ? 8'd1 : exp_b;

    // Cas speciaux EN ENTREE : detectes ici, utilises a l'etage 3
    logic a_inf, b_inf, a_nan, b_nan;
    assign a_inf = (exp_a == 8'hFF) && (frac_a == 23'd0);
    assign b_inf = (exp_b == 8'hFF) && (frac_b == 23'd0);
    assign a_nan = (exp_a == 8'hFF) && (frac_a != 23'd0);
    assign b_nan = (exp_b == 8'hFF) && (frac_b != 23'd0);

    // ---------- Etape 2 : alignement (avec G, R, S) ----------
    logic        a_is_big;
    logic        sign_big,  sign_small;
    logic [7:0]  exp_big,   exp_small, exp_diff;
    logic [23:0] mant_big,  mant_small;
    logic [26:0] small_ext, small_shifted, small_aligned;
    logic        sticky;

    assign a_is_big = (a[30:0] >= b[30:0]);           // |A| >= |B| ?

    assign exp_big    = a_is_big ? eexp_a : eexp_b;
    assign exp_small  = a_is_big ? eexp_b : eexp_a;
    assign mant_big   = a_is_big ? mant_a : mant_b;
    assign mant_small = a_is_big ? mant_b : mant_a;
    assign sign_big   = a_is_big ? sign_a : sign_b;
    assign sign_small = a_is_big ? sign_b : sign_a;

    assign exp_diff      = exp_big - exp_small;
    assign small_ext     = {mant_small, 3'b000};
    assign small_shifted = small_ext >> exp_diff;
    assign sticky        = |(small_ext & ((27'd1 << exp_diff) - 27'd1));
    assign small_aligned = {small_shifted[26:1], small_shifted[0] | sticky};

    // ---------- R1 : premiere coupure (69 bits, valid compris) ----------
    logic        p1_valid;
    logic [23:0] p1_mant_big;       // grande mantisse (les 3 zeros G R S sont ajoutes a l'etage 2)
    logic [26:0] p1_small_aligned;  // petite mantisse alignee, avec G R S
    logic [7:0]  p1_exp_big;        // exposant du plus grand
    logic        p1_sign_res;       // signe du resultat (celui du plus grand)
    logic        p1_do_sub;         // 1 = soustraction effective (signes differents)
    logic        p1_a_inf, p1_b_inf, p1_a_nan, p1_b_nan;
    logic        p1_sign_a, p1_sign_b;  // signes d'origine (cas speciaux, zero)
    logic        p1_ftz;

    always_ff @(posedge clk) begin
        if (reset) p1_valid <= 1'b0;
        else       p1_valid <= valid_in;
    end

    always_ff @(posedge clk) begin
        p1_mant_big      <= mant_big;
        p1_small_aligned <= small_aligned;
        p1_exp_big       <= exp_big;
        p1_sign_res      <= sign_big;
        p1_do_sub        <= sign_big ^ sign_small;
        p1_a_inf         <= a_inf;
        p1_b_inf         <= b_inf;
        p1_a_nan         <= a_nan;
        p1_b_nan         <= b_nan;
        p1_sign_a        <= sign_a;
        p1_sign_b        <= sign_b;
        p1_ftz           <= ftz;
    end

    // =========================================================
    // ETAGE 2 : addition / soustraction + zeros de tete (etape 3, debut de 4)
    // =========================================================

    // ---------- Etape 3 : addition / soustraction ----------
    logic [26:0] big_ext;
    logic [27:0] mant_sum;    // 28 bits : retenue + 24 bits + G R S

    assign big_ext  = {p1_mant_big, 3'b000};
    assign mant_sum = p1_do_sub ? ({1'b0, big_ext} - {1'b0, p1_small_aligned})
                                : ({1'b0, big_ext} + {1'b0, p1_small_aligned});

    // ---------- Debut de l'etape 4 : compteur de zeros en tete (0 a 27) ----------
    logic [4:0] lz;
    always_comb begin
        lz = 5'd27;
        for (int i = 0; i <= 26; i++)
            if (mant_sum[i]) lz = 26 - i;   // le 1 le plus haut gagne
    end

    // ---------- R2 : deuxieme coupure (51 bits, valid compris) ----------
    logic        p2_valid;
    logic [27:0] p2_mant_sum;
    logic [4:0]  p2_lz;
    logic [7:0]  p2_exp_big;
    logic        p2_sign_res, p2_do_sub;
    logic        p2_a_inf, p2_b_inf, p2_a_nan, p2_b_nan;
    logic        p2_sign_a, p2_sign_b;
    logic        p2_ftz;

    always_ff @(posedge clk) begin
        if (reset) p2_valid <= 1'b0;
        else       p2_valid <= p1_valid;
    end

    always_ff @(posedge clk) begin
        p2_mant_sum <= mant_sum;
        p2_lz       <= lz;
        p2_exp_big  <= p1_exp_big;
        p2_sign_res <= p1_sign_res;
        p2_do_sub   <= p1_do_sub;
        p2_a_inf    <= p1_a_inf;
        p2_b_inf    <= p1_b_inf;
        p2_a_nan    <= p1_a_nan;
        p2_b_nan    <= p1_b_nan;
        p2_sign_a   <= p1_sign_a;
        p2_sign_b   <= p1_sign_b;
        p2_ftz      <= p1_ftz;
    end

    // =========================================================
    // ETAGE 3 : normalisation, arrondi, cas speciaux, sortie (fin de 4, etapes 5-6-7)
    // =========================================================

    // ---------- Fin de l'etape 4 : normalisation ----------
    logic [26:0] mant_norm;   // le "1," en bit 26, puis 23 bits, puis G R S
    logic [9:0]  exp_norm;    // 10 bits : peut deborder (>= 255) ou devenir negatif
    logic        denorm;      // 1 si le resultat est un denormalise (mode IEEE)

    always_comb begin
        denorm = 1'b0;
        if (p2_mant_sum[27]) begin
            // Retenue : decalage a droite d'un cran, le bit qui sort est colle dans S
            mant_norm = {p2_mant_sum[27:2], p2_mant_sum[1] | p2_mant_sum[0]};
            exp_norm  = {2'b00, p2_exp_big} + 10'd1;
        end else if (p2_ftz || ({2'b00, p2_exp_big} > {5'd0, p2_lz})) begin
            // Cas normal : decalage a gauche de lz crans
            mant_norm = p2_mant_sum[26:0] << p2_lz;
            exp_norm  = {2'b00, p2_exp_big} - {5'd0, p2_lz};
        end else begin
            // Mode IEEE, resultat denormalise : on s'arrete a l'exposant minimal
            denorm    = 1'b1;
            mant_norm = p2_mant_sum[26:0] << (p2_exp_big - 8'd1);
            exp_norm  = 10'd0;
        end
    end

    // ---------- Etape 5 : arrondi au plus proche, egalite vers le pair ----------
    logic        g, r, s, lsb, round_up;
    logic [24:0] mant_round;  // 25 bits : l'arrondi peut deborder
    logic [22:0] frac_res;
    logic [9:0]  exp_res;

    assign lsb = mant_norm[3];
    assign g   = mant_norm[2];
    assign r   = mant_norm[1];
    assign s   = mant_norm[0];
    assign round_up   = g & (r | s | lsb);
    assign mant_round = {1'b0, mant_norm[26:3]} + {24'd0, round_up};

    always_comb begin
        if (denorm) begin
            frac_res = mant_round[22:0];
            exp_res  = {9'd0, mant_round[23]};
        end else if (mant_round[24]) begin
            frac_res = mant_round[23:1];
            exp_res  = exp_norm + 10'd1;
        end else begin
            frac_res = mant_round[22:0];
            exp_res  = exp_norm;
        end
    end

    // ---------- Etape 6 : cas speciaux crees par le calcul ----------
    logic res_zero, ovf, unf, inexact;
    assign res_zero = (p2_mant_sum == 28'd0);
    assign ovf      = !exp_res[9] && (exp_res >= 10'd255);
    assign unf      = p2_ftz && (exp_res[9] || (exp_res == 10'd0));
    assign inexact  = g | r | s;

    // ---------- Etape 7 : choix de la sortie (priorites) ----------
    always_comb begin
        flags = 4'b0000;
        if (p2_a_nan || p2_b_nan) begin
            result = 32'h7FC00000;                          // NaN canonique
        end else if (p2_a_inf && p2_b_inf && p2_do_sub) begin
            result = 32'h7FC00000;                          // inf - inf : indefini
            flags  = 4'b1000;                               // invalid
        end else if (p2_a_inf) begin
            result = {p2_sign_a, 8'hFF, 23'd0};             // +/- infini
        end else if (p2_b_inf) begin
            result = {p2_sign_b, 8'hFF, 23'd0};
        end else if (res_zero) begin
            result = {p2_sign_a & p2_sign_b, 31'd0};        // x - x = +0 ; (-0) + (-0) = -0
        end else if (ovf) begin
            result = {p2_sign_res, 8'hFF, 23'd0};           // -> +/- infini
            flags  = 4'b0101;                               // overflow + inexact
        end else if (unf) begin
            result = {p2_sign_res, 31'd0};                  // flush-to-zero
            flags  = 4'b0011;                               // underflow + inexact
        end else begin
            result = {p2_sign_res, exp_res[7:0], frac_res}; // cas normal (ou denormalise)
            flags  = {2'b00, denorm & inexact, inexact};
        end
    end

    assign valid_out = p2_valid;
    assign busy      = p1_valid | p2_valid;

endmodule
