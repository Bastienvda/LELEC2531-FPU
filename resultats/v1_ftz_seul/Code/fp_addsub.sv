// =============================================================
// fp_addsub.sv - Additionneur/soustracteur flottant IEEE-754 (32 bits)
// LELEC2531 - Projet P3 FPU
//
// Arrondi correct (au plus proche, egalite vers le pair) grace aux
// 3 bits supplementaires G, R, S a droite des mantisses.
// Cas speciaux : zero, infinis, NaN, overflow, underflow.
// Denormalises : FLUSH-TO-ZERO (traites comme zero, en entree et en sortie).
//
//   bit : 26 | 25 ........ 3 | 2  1  0
//          1 ,  23 bits      | G  R  S
//
// Drapeaux (flags[3:0]) :
//   flags[3] invalid   : operation invalide (inf - inf)    -> resultat NaN
//   flags[2] overflow  : resultat trop grand               -> +/- infini
//   flags[1] underflow : resultat trop petit (flush)       -> +/- 0
//   flags[0] inexact   : le resultat a du etre arrondi
// =============================================================

module fp_addsub (
    input  logic [31:0] a,       // operande A (IEEE-754 simple precision)
    input  logic [31:0] b,       // operande B
    input  logic        sub,     // 0 = A + B, 1 = A - B
    output logic [31:0] result,  // resultat
    output logic [3:0]  flags    // {invalid, overflow, underflow, inexact}
);

    // ---------- Etape 1 : decomposition (unpack) ----------
    logic        sign_a, sign_b;
    logic [7:0]  exp_a,  exp_b;
    logic [22:0] frac_a, frac_b;
    logic [23:0] mant_a, mant_b;   // 1 implicite + 23 bits

    assign sign_a = a[31];
    assign exp_a  = a[30:23];
    assign frac_a = a[22:0];

    assign sign_b = b[31] ^ sub;   // A - B = A + (-B)
    assign exp_b  = b[30:23];
    assign frac_b = b[22:0];

    // Flush-to-zero en entree : si l'exposant vaut 0 (zero OU denormalise),
    // toute la mantisse est mise a 0 -> le nombre est traite comme un zero.
    assign mant_a = (exp_a == 8'd0) ? 24'd0 : {1'b1, frac_a};
    assign mant_b = (exp_b == 8'd0) ? 24'd0 : {1'b1, frac_b};

    // Detection des cas speciaux EN ENTREE (en parallele du calcul)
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
    logic [26:0] big_ext,   small_ext;     // 24 bits + G R S (a 0 au depart)
    logic [26:0] small_shifted;
    logic        sticky;
    logic [26:0] small_aligned;

    // Compare |A| et |B| : exposant d'abord, puis mantisse
    assign a_is_big = (a[30:0] >= b[30:0]);

    assign exp_big    = a_is_big ? exp_a  : exp_b;
    assign exp_small  = a_is_big ? exp_b  : exp_a;
    assign mant_big   = a_is_big ? mant_a : mant_b;
    assign mant_small = a_is_big ? mant_b : mant_a;
    assign sign_big   = a_is_big ? sign_a : sign_b;
    assign sign_small = a_is_big ? sign_b : sign_a;

    assign exp_diff = exp_big - exp_small;

    // On ajoute 3 zeros a droite : la place pour G, R, S
    assign big_ext   = {mant_big,   3'b000};
    assign small_ext = {mant_small, 3'b000};

    // Decalage : les bits qui sortent tombent d'abord dans G et R
    assign small_shifted = small_ext >> exp_diff;

    // Sticky : OU de tous les bits qui sont sortis completement a droite.
    // Le masque ((1 << exp_diff) - 1) selectionne les exp_diff bits de poids
    // faible, c'est-a-dire exactement ceux qui ont ete perdus.
    // (si exp_diff >= 27, le masque vaut 111...1 : tout est perdu)
    assign sticky = |(small_ext & ((27'd1 << exp_diff) - 27'd1));

    // Le sticky "colle" dans le bit S (bit 0)
    assign small_aligned = {small_shifted[26:1], small_shifted[0] | sticky};

    // ---------- Etape 3 : addition / soustraction ----------
    logic        do_sub;
    logic        sign_res;
    logic [27:0] mant_sum;    // 28 bits : retenue + 24 bits + G R S

    assign do_sub   = sign_big ^ sign_small;
    assign sign_res = sign_big;

    assign mant_sum = do_sub ? ({1'b0, big_ext} - {1'b0, small_aligned})
                             : ({1'b0, big_ext} + {1'b0, small_aligned});

    // ---------- Etape 4 : normalisation ----------
    logic [4:0]  lz;          // zeros en tete (0 a 27)
    logic [26:0] mant_norm;   // le "1," en bit 26, puis 23 bits, puis G R S
    logic [9:0]  exp_norm;    // 10 bits : peut deborder (>= 255) ou devenir negatif

    // Compteur de zeros en tete sur les 27 bits (bit 26 = position du "1,")
    always_comb begin
        lz = 5'd27;
        for (int i = 0; i <= 26; i++)
            if (mant_sum[i]) lz = 26 - i;   // le 1 le plus haut gagne
    end

    always_comb begin
        if (mant_sum[27]) begin
            // Retenue : decalage a droite d'un cran.
            // Le bit qui sort ne doit pas etre perdu : on le colle dans S.
            mant_norm = {mant_sum[27:2], mant_sum[1] | mant_sum[0]};
            exp_norm  = {2'b00, exp_big} + 10'd1;
        end else begin
            // Zeros en tete : decalage a gauche (des zeros entrent a droite)
            mant_norm = mant_sum[26:0] << lz;
            exp_norm  = {2'b00, exp_big} - {5'd0, lz};
        end
    end

    // ---------- Etape 5 : arrondi au plus proche, egalite vers le pair ----------
    logic        g, r, s, lsb, round_up;
    logic [24:0] mant_round;  // 25 bits : l'arrondi peut deborder
    logic [22:0] frac_res;
    logic [9:0]  exp_res;

    assign lsb = mant_norm[3];   // dernier bit garde
    assign g   = mant_norm[2];
    assign r   = mant_norm[1];
    assign s   = mant_norm[0];

    // G=0 : on garde | G=1 et (R ou S) : on monte | G=1, R=S=0 : vers le pair
    assign round_up = g & (r | s | lsb);

    assign mant_round = {1'b0, mant_norm[26:3]} + {24'd0, round_up};

    // Si l'arrondi deborde (1,111...1 + 1 = 10,000...0) : on renormalise
    always_comb begin
        if (mant_round[24]) begin
            frac_res = mant_round[23:1];
            exp_res  = exp_norm + 10'd1;
        end else begin
            frac_res = mant_round[22:0];
            exp_res  = exp_norm;
        end
    end

    // ---------- Etape 6 : cas speciaux CREES PAR LE CALCUL ----------
    logic res_zero, ovf, unf, inexact;

    // Resultat exactement nul (ex. 1.5 - 1.5, ou 0 + 0)
    assign res_zero = (mant_sum == 28'd0);

    // exp_res est un nombre de 10 bits en complement a deux :
    //   bit 9 = 1  -> negatif
    assign ovf = !exp_res[9] && (exp_res >= 10'd255);       // trop grand
    assign unf =  exp_res[9] || (exp_res == 10'd0);         // trop petit

    // Inexact : des bits non nuls ont ete perdus a l'arrondi
    assign inexact = g | r | s;

    // ---------- Etape 7 : choix de la sortie (priorites) ----------
    always_comb begin
        flags = 4'b0000;
        if (a_nan || b_nan) begin
            result = 32'h7FC00000;                       // NaN canonique
        end else if (a_inf && b_inf && do_sub) begin
            result = 32'h7FC00000;                       // inf - inf : indefini
            flags  = 4'b1000;                            // invalid
        end else if (a_inf) begin
            result = {sign_a, 8'hFF, 23'd0};             // +/- infini
        end else if (b_inf) begin
            result = {sign_b, 8'hFF, 23'd0};
        end else if (res_zero) begin
            // x - x = +0 ; seul (-0) + (-0) donne -0
            result = {sign_a & sign_b, 31'd0};
        end else if (ovf) begin
            result = {sign_res, 8'hFF, 23'd0};           // -> +/- infini
            flags  = 4'b0101;                            // overflow + inexact
        end else if (unf) begin
            result = {sign_res, 31'd0};                  // flush-to-zero
            flags  = 4'b0011;                            // underflow + inexact
        end else begin
            result = {sign_res, exp_res[7:0], frac_res}; // cas normal
            flags  = {3'b000, inexact};
        end
    end

endmodule