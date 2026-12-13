// =============================================================
// fp_mul_pipe.sv - Multiplieur flottant IEEE-754 (32 bits), PIPELINE en 3 etages
// LELEC2531 - Projet P3 FPU
//
// Meme interface et meme latence que fp_addsub_pipe : fpu_top fait travailler
// les deux unites en parallele et choisit le resultat selon l'operation.
// Meme decoupage aussi : l'etage 2 compte les zeros de tete, l'etage 3
// decale et arrondit. Voir MULTIPLICATION.md pour le principe.
//
//   a, b, ftz ─► [ ETAGE 1 ] ─► R1 ─► [ ETAGE 2 ] ─► R2 ─► [ ETAGE 3 ] ─► result, flags
//                decomposition       zeros de tete        decalage, arrondi,
//                + produit 24x24     + exposant           cas speciaux, sortie
//                + somme des         + choix du decalage
//                  exposants
//
// Principe : (-1)^sa 1,ma 2^ea x (-1)^sb 1,mb 2^eb = (-1)^(sa^sb) (1,ma x 1,mb) 2^(ea+eb)
//   - le produit des mantisses (24 x 24 = 48 bits) utilise les multiplieurs
//     cables du FPGA (Quartus les choisit pour l'operateur *) ;
//   - avec des nombres normaux, le produit est entre 1 et 4 ; avec des
//     denormalises (mode IEEE), il peut commencer par beaucoup de zeros ;
//   - arrondi au plus proche, egalite vers le pair, avec G, R, S comme pour
//     l'addition ; resultat trop petit (mode IEEE) -> denormalise.
//
// Drapeaux (flags[3:0]) : {invalid, overflow, underflow, inexact}, memes
// conventions que fp_addsub :
//   NaN en entree -> NaN canonique, aucun drapeau ;  inf x 0 -> NaN, invalid ;
//   resultat trop grand -> +/- infini, overflow + inexact ;
//   flush-to-zero et resultat sous le plus petit normal -> +/- 0, underflow + inexact ;
//   mode IEEE : underflow = (trop petit avant arrondi) ET inexact.
//
// Regle d'or du pipeline (comme fp_addsub_pipe) : tout ce dont un etage aura
// besoin plus tard voyage avec le calcul dans R1 puis R2. Seuls les bits
// valid ont une remise a zero.
// Modele de reference bit a bit : rtl_mul dans fpu_model.py.
// =============================================================

module fp_mul_pipe (
    input  logic        clk,       // horloge
    input  logic        reset,     // remise a zero (synchrone, active a 1)
    input  logic        valid_in,  // 1 = un calcul entre dans le pipeline ce cycle-ci
    input  logic [31:0] a,         // operande A (IEEE-754 simple precision)
    input  logic [31:0] b,         // operande B
    input  logic        ftz,       // 1 = flush-to-zero, 0 = denormalises IEEE
    output logic        valid_out, // 1 = result et flags sont ceux d'un calcul
    output logic        busy,      // 1 = au moins un calcul dans R1 ou R2
    output logic [31:0] result,    // resultat
    output logic [3:0]  flags      // {invalid, overflow, underflow, inexact}
);

    // =========================================================
    // ETAGE 1 : decomposition, produit des mantisses, somme des exposants
    // =========================================================
    logic        sign_a, sign_b;
    logic [7:0]  exp_a,  exp_b;
    logic [22:0] frac_a, frac_b;

    assign sign_a = a[31];
    assign exp_a  = a[30:23];
    assign frac_a = a[22:0];
    assign sign_b = b[31];
    assign exp_b  = b[30:23];
    assign frac_b = b[22:0];

    // Mantisse : 1,frac (normal) ; 0,frac (denormalise, mode IEEE) ; 0 (denormalise, flush-to-zero)
    // Exposant effectif : 1 pour un denormalise (exposant reel -126, comme l'exposant stocke 1)
    logic [23:0] mant_a, mant_b;
    logic [7:0]  eexp_a, eexp_b;
    assign mant_a = (exp_a != 8'd0) ? {1'b1, frac_a} : (ftz ? 24'd0 : {1'b0, frac_a});
    assign mant_b = (exp_b != 8'd0) ? {1'b1, frac_b} : (ftz ? 24'd0 : {1'b0, frac_b});
    assign eexp_a = (exp_a == 8'd0) ? 8'd1 : exp_a;
    assign eexp_b = (exp_b == 8'd0) ? 8'd1 : exp_b;

    // Cas speciaux EN ENTREE : detectes ici, utilises a l'etage 3
    logic a_inf, b_inf, a_nan, b_nan, a_zero, b_zero;
    assign a_inf  = (exp_a == 8'hFF) && (frac_a == 23'd0);
    assign b_inf  = (exp_b == 8'hFF) && (frac_b == 23'd0);
    assign a_nan  = (exp_a == 8'hFF) && (frac_a != 23'd0);
    assign b_nan  = (exp_b == 8'hFF) && (frac_b != 23'd0);
    assign a_zero = (exp_a == 8'd0) && (ftz || (frac_a == 23'd0));   // zero, ou denormalise vide (FTZ)
    assign b_zero = (exp_b == 8'd0) && (ftz || (frac_b == 23'd0));

    // Produit 24 x 24 = 48 bits (multiplieurs cables du FPGA)
    logic [47:0] prod;
    assign prod = mant_a * mant_b;

    // Le "1," du produit normalise sera en bit 47 ; son exposant (biaise) vaut
    // eA + eB - 126 - (zeros de tete). On calcule ici la partie eA + eB - 126.
    // 10 bits en complement a deux : de -124 a 382.
    logic [9:0] e_sum;
    assign e_sum = {2'b00, eexp_a} + {2'b00, eexp_b} - 10'd126;

    // ---------- R1 : premiere coupure (67 bits, valid compris) ----------
    logic        p1_valid;
    logic [47:0] p1_prod;
    logic [9:0]  p1_esum;
    logic        p1_sign;
    logic        p1_a_nan, p1_b_nan, p1_a_inf, p1_b_inf, p1_a_zero, p1_b_zero;
    logic        p1_ftz;

    always_ff @(posedge clk) begin
        if (reset) p1_valid <= 1'b0;
        else       p1_valid <= valid_in;
    end

    always_ff @(posedge clk) begin
        p1_prod   <= prod;
        p1_esum   <= e_sum;
        p1_sign   <= sign_a ^ sign_b;
        p1_a_nan  <= a_nan;
        p1_b_nan  <= b_nan;
        p1_a_inf  <= a_inf;
        p1_b_inf  <= b_inf;
        p1_a_zero <= a_zero;
        p1_b_zero <= b_zero;
        p1_ftz    <= ftz;
    end

    // =========================================================
    // ETAGE 2 : zeros de tete, exposant normalise, choix du decalage
    // =========================================================

    // Zeros de tete du produit (0 a 47 ; 48 si le produit est nul)
    logic [5:0] lz;
    always_comb begin
        lz = 6'd48;
        for (int i = 0; i <= 47; i++)
            if (p1_prod[i]) lz = 6'(47 - i);   // le 1 le plus haut gagne
    end

    logic [9:0] e_norm;      // exposant du resultat normalise (signe, AVANT arrondi)
    logic       denorm;      // resultat trop petit -> denormalise (mode IEEE seulement)
    logic [9:0] esum_m1;     // e_sum - 1
    logic [9:0] un_m_esum;   // 1 - e_sum
    logic [5:0] shl, shr;    // decalage a gauche / a droite (l'un des deux est nul)

    assign e_norm    = p1_esum - {4'd0, lz};
    assign denorm    = !p1_ftz && (e_norm[9] || (e_norm == 10'd0));   // e_norm < 1
    assign esum_m1   = p1_esum - 10'd1;
    assign un_m_esum = 10'd1 - p1_esum;

    always_comb begin
        if (!denorm) begin
            // Cas normal (ou flush-to-zero) : on met le 1 de tete en bit 47
            shl = lz;
            shr = 6'd0;
        end else if (!esum_m1[9]) begin
            // Trop petit, mais e_sum >= 1 : on s'arrete a l'exposant minimal 1
            // (decalage a gauche de e_sum - 1 seulement, toujours < lz)
            shl = esum_m1[5:0];
            shr = 6'd0;
        end else begin
            // Encore plus petit : il faut decaler A DROITE de 1 - e_sum
            // (sature a 63 : au-dela de 48, tout part dans le sticky)
            shl = 6'd0;
            shr = (un_m_esum > 10'd63) ? 6'd63 : un_m_esum[5:0];
        end
    end

    // ---------- R2 : deuxieme coupure (79 bits, valid compris) ----------
    logic        p2_valid;
    logic [47:0] p2_prod;
    logic [5:0]  p2_shl, p2_shr;
    logic [9:0]  p2_enorm;
    logic        p2_denorm;
    logic        p2_sign;
    logic        p2_a_nan, p2_b_nan, p2_a_inf, p2_b_inf, p2_a_zero, p2_b_zero;
    logic        p2_ftz;

    always_ff @(posedge clk) begin
        if (reset) p2_valid <= 1'b0;
        else       p2_valid <= p1_valid;
    end

    always_ff @(posedge clk) begin
        p2_prod   <= p1_prod;
        p2_shl    <= shl;
        p2_shr    <= shr;
        p2_enorm  <= e_norm;
        p2_denorm <= denorm;
        p2_sign   <= p1_sign;
        p2_a_nan  <= p1_a_nan;
        p2_b_nan  <= p1_b_nan;
        p2_a_inf  <= p1_a_inf;
        p2_b_inf  <= p1_b_inf;
        p2_a_zero <= p1_a_zero;
        p2_b_zero <= p1_b_zero;
        p2_ftz    <= p1_ftz;
    end

    // =========================================================
    // ETAGE 3 : decalage, arrondi, cas speciaux, sortie
    // =========================================================

    // Decalage (a gauche OU a droite). Les bits qui sortent a droite vont dans
    // le sticky ; le masque ((1 << shr) - 1) selectionne exactement ces bits
    // (si shr >= 48, il vaut 111...1 : tout est perdu).
    logic [47:0] m;
    logic        st;
    assign m  = (p2_prod << p2_shl) >> p2_shr;
    assign st = |(p2_prod & ((48'd1 << p2_shr) - 48'd1));

    // Arrondi au plus proche, egalite vers le pair, sur les bits 47..24
    //   bit : 47 | 46 ........ 24 | 23  22  21..0
    //          1 ,    23 bits     |  G   R   S
    logic        lsb, g, r, s, round_up;
    logic [24:0] mant_round;  // 25 bits : l'arrondi peut deborder
    logic [22:0] frac_res;
    logic [9:0]  exp_res;

    assign lsb = m[24];
    assign g   = m[23];
    assign r   = m[22];
    assign s   = (|m[21:0]) | st;
    assign round_up   = g & (r | s | lsb);
    assign mant_round = {1'b0, m[47:24]} + {24'd0, round_up};

    always_comb begin
        if (p2_denorm) begin
            // Denormalise : champ exposant = 0, sauf si l'arrondi fait apparaitre
            // un 1 en bit 23 : on retombe sur le plus petit normal (exposant 1)
            frac_res = mant_round[22:0];
            exp_res  = {9'd0, mant_round[23]};
        end else if (mant_round[24]) begin
            // L'arrondi deborde (1,111...1 + 1 = 10,000...0) : on renormalise
            frac_res = mant_round[23:1];
            exp_res  = p2_enorm + 10'd1;
        end else begin
            frac_res = mant_round[22:0];
            exp_res  = p2_enorm;
        end
    end

    // Cas speciaux crees par le calcul
    logic ovf, unf, inexact;
    assign ovf     = !exp_res[9] && (exp_res >= 10'd255);          // trop grand
    assign unf     = p2_ftz && (exp_res[9] || (exp_res == 10'd0)); // flush-to-zero : trop petit
    assign inexact = g | r | s;

    // Choix de la sortie (priorites)
    always_comb begin
        flags = 4'b0000;
        if (p2_a_nan || p2_b_nan) begin
            result = 32'h7FC00000;                           // NaN canonique
        end else if ((p2_a_inf && p2_b_zero) || (p2_b_inf && p2_a_zero)) begin
            result = 32'h7FC00000;                           // inf x 0 : indefini
            flags  = 4'b1000;                                // invalid
        end else if (p2_a_inf || p2_b_inf) begin
            result = {p2_sign, 8'hFF, 23'd0};                // +/- infini
        end else if (p2_a_zero || p2_b_zero) begin
            result = {p2_sign, 31'd0};                       // +/- zero
        end else if (ovf) begin
            result = {p2_sign, 8'hFF, 23'd0};                // -> +/- infini
            flags  = 4'b0101;                                // overflow + inexact
        end else if (unf) begin
            result = {p2_sign, 31'd0};                       // flush-to-zero
            flags  = 4'b0011;                                // underflow + inexact
        end else begin
            result = {p2_sign, exp_res[7:0], frac_res};      // cas normal (ou denormalise)
            flags  = {2'b00, p2_denorm & inexact, inexact};
        end
    end

    assign valid_out = p2_valid;
    assign busy      = p1_valid | p2_valid;

endmodule
