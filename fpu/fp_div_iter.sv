// =============================================================
// fp_div_iter.sv - Diviseur flottant IEEE-754 (32 bits), ITERATIF
// LELEC2531 - Projet P3 FPU
//
// Meme interface que fp_addsub_pipe et fp_mul_pipe (valid_in, valid_out, busy,
// result, flags), plus le drapeau div_zero. Mais ce n'est PAS un pipeline :
// la division se fait bit a bit, avec UNE seule soustraction reutilisee
// pendant 26 cycles. Un calcul a la fois : un valid_in qui arrive pendant un
// calcul est ignore (fpu_top n'en envoie pas : il ignore les commandes tant
// que busy = 1). Voir DIVISION.md pour le principe.
//
//   a, b, ftz ─► [ 1 ] ─► [ 2 ] ─► [ 3 : 26 cycles ] ─► [ 4 ] ─► [ 5 ] ─► result, flags
//                decom-    zeros de    un bit du          decalage   arrondi,
//                position  tete,       quotient par       (denor-    cas speciaux,
//                          exposant    cycle              malise)    sortie
//
// Une machine d'etats enchaine les etapes :
//   ATTENTE   : rien a faire ; au valid_in, etape 1 (decomposition memorisee)
//   NORMALISE : etape 2, 1 cycle
//   DIVISE    : etape 3, 26 cycles
//   DECALE    : etape 4, 1 cycle
//   ARRONDI   : etape 5, 1 cycle, valid_out = 1 (fpu_top capture le resultat)
// Latence : 30 cycles entre le valid_in et le front ou fpu_top capture le
// resultat (1 + 1 + 26 + 1 + 1), soit 0,6 us a 50 MHz.
//
// Principe : (-1)^sa 1,ma 2^ea / (-1)^sb 1,mb 2^eb = (-1)^(sa^sb) (1,ma / 1,mb) 2^(ea-eb)
//   - les deux mantisses sont d'abord normalisees (1 en bit 23), meme les
//     denormalises (mode IEEE) : on compte leurs zeros de tete ;
//   - si la mantisse de A est plus petite que celle de B, on la double : le
//     quotient est alors entre 1 et 2, son premier bit vaut toujours 1 ;
//   - division "avec restauration", comme a la main en binaire : a chaque
//     cycle, si reste >= diviseur, le bit du quotient vaut 1 et on soustrait ;
//     puis le reste est decale d'un rang ;
//   - 26 bits de quotient : 1 + 23 bits de mantisse + G + R ; le reste final
//     non nul donne le sticky S. Arrondi au plus proche, egalite vers le pair ;
//     resultat trop petit (mode IEEE) -> denormalise.
//
// Drapeaux (flags[3:0]) : {invalid, overflow, underflow, inexact}, memes
// conventions que fp_addsub et fp_mul_pipe :
//   NaN en entree -> NaN canonique, aucun drapeau ;
//   0 / 0 et inf / inf -> NaN, invalid ;
//   nombre fini non nul / 0 -> +/- infini, div_zero = 1 (5e drapeau de la norme) ;
//   resultat trop grand -> +/- infini, overflow + inexact ;
//   flush-to-zero et resultat sous le plus petit normal -> +/- 0, underflow + inexact ;
//   mode IEEE : underflow = (trop petit avant arrondi) ET inexact.
//
// Regle d'or (comme dans les pipelines) : tout ce dont une etape aura besoin
// plus tard est memorise au valid_in, y compris ftz. Seul l'etat a une remise
// a zero.
// Modele de reference bit a bit : rtl_div dans fpu_model.py.
// =============================================================

module fp_div_iter (
    input  logic        clk,       // horloge
    input  logic        reset,     // remise a zero (synchrone, active a 1)
    input  logic        valid_in,  // 1 = un calcul commence ce cycle-ci (ignore si busy)
    input  logic [31:0] a,         // operande A, le dividende (IEEE-754 simple precision)
    input  logic [31:0] b,         // operande B, le diviseur
    input  logic        ftz,       // 1 = flush-to-zero, 0 = denormalises IEEE
    output logic        valid_out, // 1 = result, flags et div_zero sont ceux du calcul
    output logic        busy,      // 1 = un calcul est en cours
    output logic [31:0] result,    // resultat
    output logic [3:0]  flags,     // {invalid, overflow, underflow, inexact}
    output logic        div_zero   // division d'un nombre fini non nul par zero
);

    // ---------- La machine d'etats ----------
    typedef enum logic [2:0] {ATTENTE, NORMALISE, DIVISE, DECALE, ARRONDI} etat_t;
    etat_t etat;

    // =========================================================
    // ETAPE 1 : decomposition (combinatoire sur les entrees, memorisee au valid_in)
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

    // Cas speciaux EN ENTREE : detectes ici, utilises a l'etape 5
    logic a_inf, b_inf, a_nan, b_nan, a_zero, b_zero;
    assign a_inf  = (exp_a == 8'hFF) && (frac_a == 23'd0);
    assign b_inf  = (exp_b == 8'hFF) && (frac_b == 23'd0);
    assign a_nan  = (exp_a == 8'hFF) && (frac_a != 23'd0);
    assign b_nan  = (exp_b == 8'hFF) && (frac_b != 23'd0);
    assign a_zero = (exp_a == 8'd0) && (ftz || (frac_a == 23'd0));   // zero, ou denormalise vide (FTZ)
    assign b_zero = (exp_b == 8'd0) && (ftz || (frac_b == 23'd0));

    // Registres de l'etape 1 (memorises au valid_in, constants pendant tout le calcul)
    logic [23:0] d1_mant_a, d1_mant_b;
    logic [7:0]  d1_eexp_a, d1_eexp_b;
    logic        d1_sign;
    logic        d1_a_nan, d1_b_nan, d1_a_inf, d1_b_inf, d1_a_zero, d1_b_zero;
    logic        d1_ftz;

    // =========================================================
    // ETAPE 2 : zeros de tete, mantisses normalisees, exposant, decalage
    // =========================================================

    // Zeros de tete des mantisses (0 a 23 ; 24 si la mantisse est nulle)
    logic [4:0] lz_a, lz_b;
    always_comb begin
        lz_a = 5'd24;
        for (int i = 0; i <= 23; i++)
            if (d1_mant_a[i]) lz_a = 5'(23 - i);   // le 1 le plus haut gagne
    end
    always_comb begin
        lz_b = 5'd24;
        for (int i = 0; i <= 23; i++)
            if (d1_mant_b[i]) lz_b = 5'(23 - i);
    end

    logic [23:0] norm_a, norm_b;   // mantisses normalisees : le 1 de tete en bit 23
    logic        ge;               // norm_a >= norm_b : le quotient est deja entre 1 et 2
    logic [24:0] rem_init;         // reste de depart : norm_a, ou 2 x norm_a
    logic [9:0]  e_q;              // exposant (biaise) du quotient, signe, AVANT arrondi

    assign norm_a   = d1_mant_a << lz_a;
    assign norm_b   = d1_mant_b << lz_b;
    assign ge       = (norm_a >= norm_b);
    assign rem_init = ge ? {1'b0, norm_a} : {norm_a, 1'b0};

    // e_q = eA - eB + lzB - lzA + 126 + ge   (10 bits en complement a deux : -150 a 403)
    assign e_q     = {2'b00, d1_eexp_a} - {2'b00, d1_eexp_b} + {5'd0, lz_b} - {5'd0, lz_a}
                   + 10'd126 + {9'd0, ge};

    // Registres de l'etape 2 (pour la suite du calcul)
    logic [23:0] d2_div;           // le diviseur normalise
    logic [9:0]  d2_eq;

    // Resultat denormalise ? Calcule depuis d2_eq PENDANT la division (on a 26
    // cycles devant soi) : cela raccourcit le chemin de l'etape 2.
    logic        denorm;           // resultat trop petit -> denormalise (mode IEEE seulement)
    logic [9:0]  un_m_eq;          // 1 - e_q
    logic [4:0]  shr;              // decalage a droite pour un denormalise (0 sinon)
    assign denorm  = !d1_ftz && (d2_eq[9] || (d2_eq == 10'd0));   // e_q < 1
    assign un_m_eq = 10'd1 - d2_eq;
    // Sature a 31 : au-dela de 26, tous les bits du quotient partent dans le sticky
    assign shr     = !denorm ? 5'd0 : ((un_m_eq > 10'd31) ? 5'd31 : un_m_eq[4:0]);

    logic        d3_denorm;        // memorises pendant la division (etape 3)
    logic [4:0]  d3_shr;

    // =========================================================
    // ETAPE 3 : division avec restauration, un bit du quotient par cycle
    // =========================================================
    // Invariant : reste < 2 x diviseur < 2^25, donc 25 bits suffisent.
    logic [24:0] rem;              // le reste partiel
    logic [25:0] quo;              // le quotient, construit bit apres bit (26 bits)
    logic [4:0]  cpt;              // iterations restantes - 1

    logic [25:0] diff;             // reste - diviseur (26 bits : le bit 25 est le signe)
    logic        q_bit;            // le bit du quotient de ce cycle
    logic [24:0] rem_next;         // le nouveau reste, decale d'un rang

    assign diff     = {1'b0, rem} - {2'b00, d2_div};
    assign q_bit    = !diff[25];                            // reste >= diviseur
    // Apres la soustraction (ou sans), le reste est < diviseur < 2^24 : on garde 24 bits
    assign rem_next = q_bit ? {diff[23:0], 1'b0} : {rem[23:0], 1'b0};

    // =========================================================
    // ETAPE 4 : decalage a droite pour un denormalise, sticky
    // =========================================================
    // Les bits qui sortent a droite vont dans le sticky, avec le reste non nul.
    // Le masque ((1 << shr) - 1) selectionne exactement les bits sortis
    // (si shr >= 26, il vaut 111...1 : tout est perdu).
    logic [25:0] m_shift;
    logic        st_shift;
    assign m_shift  = quo >> d3_shr;
    assign st_shift = (|(quo & ((26'd1 << d3_shr) - 26'd1))) | (|rem);

    logic [25:0] d4_m;             // quotient decale
    logic        d4_st;            // sticky

    // =========================================================
    // ETAPE 5 : arrondi, cas speciaux, sortie
    // =========================================================
    // Arrondi au plus proche, egalite vers le pair, sur les bits 25..2
    //   bit : 25 | 24 ........ 2 | 1   0   (reste)
    //          1 ,    23 bits    | G   R   S
    logic        lsb, g, r, s, round_up;
    logic [24:0] mant_round;       // 25 bits : l'arrondi peut deborder
    logic [22:0] frac_res;
    logic [9:0]  exp_res;

    assign lsb = d4_m[2];
    assign g   = d4_m[1];
    assign r   = d4_m[0];
    assign s   = d4_st;
    assign round_up   = g & (r | s | lsb);
    assign mant_round = {1'b0, d4_m[25:2]} + {24'd0, round_up};

    always_comb begin
        if (d3_denorm) begin
            // Denormalise : champ exposant = 0, sauf si l'arrondi fait apparaitre
            // un 1 en bit 23 : on retombe sur le plus petit normal (exposant 1)
            frac_res = mant_round[22:0];
            exp_res  = {9'd0, mant_round[23]};
        end else if (mant_round[24]) begin
            // L'arrondi deborde (1,111...1 + 1 = 10,000...0) : on renormalise
            frac_res = mant_round[23:1];
            exp_res  = d2_eq + 10'd1;
        end else begin
            frac_res = mant_round[22:0];
            exp_res  = d2_eq;
        end
    end

    // Cas speciaux crees par le calcul
    logic ovf, unf, inexact;
    assign ovf     = !exp_res[9] && (exp_res >= 10'd255);           // trop grand
    assign unf     = d1_ftz && (exp_res[9] || (exp_res == 10'd0));  // flush-to-zero : trop petit
    assign inexact = g | r | s;

    // Choix de la sortie (priorites)
    always_comb begin
        flags    = 4'b0000;
        div_zero = 1'b0;
        if (d1_a_nan || d1_b_nan) begin
            result = 32'h7FC00000;                           // NaN canonique
        end else if ((d1_a_inf && d1_b_inf) || (d1_a_zero && d1_b_zero)) begin
            result = 32'h7FC00000;                           // inf / inf, 0 / 0 : indefini
            flags  = 4'b1000;                                // invalid
        end else if (d1_a_inf) begin
            result = {d1_sign, 8'hFF, 23'd0};                // inf / fini : +/- infini
        end else if (d1_b_zero) begin
            result   = {d1_sign, 8'hFF, 23'd0};              // fini non nul / 0 : +/- infini
            div_zero = 1'b1;                                 // division par zero
        end else if (d1_a_zero || d1_b_inf) begin
            result = {d1_sign, 31'd0};                       // 0 / x, fini / inf : +/- zero
        end else if (ovf) begin
            result = {d1_sign, 8'hFF, 23'd0};                // -> +/- infini
            flags  = 4'b0101;                                // overflow + inexact
        end else if (unf) begin
            result = {d1_sign, 31'd0};                       // flush-to-zero
            flags  = 4'b0011;                                // underflow + inexact
        end else begin
            result = {d1_sign, exp_res[7:0], frac_res};      // cas normal (ou denormalise)
            flags  = {2'b00, d3_denorm & inexact, inexact};
        end
    end

    // =========================================================
    // Logique sequentielle : la machine d'etats et ses registres
    // =========================================================
    always_ff @(posedge clk) begin
        if (reset) etat <= ATTENTE;
        else case (etat)
            ATTENTE:   if (valid_in)     etat <= NORMALISE;
            NORMALISE:                   etat <= DIVISE;
            DIVISE:    if (cpt == 5'd0)  etat <= DECALE;
            DECALE:                      etat <= ARRONDI;
            default:                     etat <= ATTENTE;    // ARRONDI : le resultat est sorti
        endcase
    end

    always_ff @(posedge clk) begin
        case (etat)
            ATTENTE: if (valid_in) begin             // etape 1 : on memorise le calcul
                d1_mant_a <= mant_a;
                d1_mant_b <= mant_b;
                d1_eexp_a <= eexp_a;
                d1_eexp_b <= eexp_b;
                d1_sign   <= sign_a ^ sign_b;
                d1_a_nan  <= a_nan;
                d1_b_nan  <= b_nan;
                d1_a_inf  <= a_inf;
                d1_b_inf  <= b_inf;
                d1_a_zero <= a_zero;
                d1_b_zero <= b_zero;
                d1_ftz    <= ftz;
            end
            NORMALISE: begin                         // etape 2 : on prepare la division
                rem       <= rem_init;
                d2_div    <= norm_b;
                quo       <= 26'd0;
                cpt       <= 5'd25;                  // 26 iterations : cpt = 25 ... 0
                d2_eq     <= e_q;
            end
            DIVISE: begin                            // etape 3 : un bit du quotient
                rem       <= rem_next;
                quo       <= {quo[24:0], q_bit};
                cpt       <= cpt - 5'd1;
                d3_denorm <= denorm;                 // (constants pendant la division)
                d3_shr    <= shr;
            end
            DECALE: begin                            // etape 4 : decalage et sticky
                d4_m  <= m_shift;
                d4_st <= st_shift;
            end
            default: ;                               // ARRONDI : combinatoire, rien a memoriser
        endcase
    end

    assign valid_out = (etat == ARRONDI);
    assign busy      = (etat != ATTENTE);

endmodule
