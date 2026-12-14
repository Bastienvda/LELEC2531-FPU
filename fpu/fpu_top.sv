// =============================================================
// fpu_top.sv - Enveloppe sequentielle du FPU (interface imposee)
// LELEC2531 - Projet P3 FPU
//
// VERSION PIPELINEE : deux unites de calcul en 3 etages, en parallele :
//   fp_addsub_pipe (addition, soustraction) et fp_mul_pipe (multiplication).
// Elles ont la meme latence : les deux calculent a chaque start, et on
// garde a la sortie le resultat de l'unite demandee par l'operation.
// + une 3e unite, ITERATIVE : fp_div_iter (division, un bit du quotient par
// cycle, 30 cycles). Elle ne demarre que pour une division.
// La version multicycle (coeur combinatoire fp_addsub, 2 cycles et une
// contrainte multicycle) est celle du tag v-base.
//
// Contient les registres demandes par l'enonce :
//   - 1 registre d'entree de 32 bits
//   - 2 registres de configuration de 8 bits (ecrits par le Pi / le processeur)
//   - 1 registre de sortie de 32 bits
// + un registre de statut (lecture seule) et deux registres internes A et B
// qui memorisent les operandes.
//
// Les deux registres de configuration ont des roles distincts :
//   - config 0 = COMMANDE : ce qu'il faut faire maintenant (charger A ou B,
//                           choisir l'operation, lancer le calcul) ;
//   - config 1 = MODE     : comment calculer (flush-to-zero ou IEEE). Le mode
//                           reste valable pour tous les calculs suivants.
//
// Carte des adresses (addr, 3 bits) - inchangee par le pipeline :
//   0 : registre d'entree   (lecture / ecriture)
//   1 : config 0 = commande (lecture / ecriture)
//         [1:0] op     : 00 = A + B, 01 = A - B, 10 = A x B, 11 = A / B
//         [2]   load_a : recopier le registre d'entree dans A
//         [3]   load_b : recopier le registre d'entree dans B
//         [4]   start  : lancer le calcul (avec les A et B a jour)
//         [7:5] reserves
//   2 : config 1 = mode     (lecture / ecriture)
//         [0]   ftz    : 1 = flush-to-zero, 0 = denormalises IEEE (par defaut)
//         [7:1] reserves (ex. mode d'arrondi : seul l'arrondi au plus proche existe)
//   3 : registre de sortie  (lecture seule)
//   4 : statut              (lecture seule)
//         [0]   done   : le resultat est pret
//         [4:1] flags  : {invalid, overflow, underflow, inexact}
//         [5]   busy   : un calcul est en cours
//         [6]   div_zero : division d'un nombre fini non nul par zero
//                          (5e drapeau de la norme ; 0 pour les autres operations)
//   5 a 7 : non utilisees (lues a 0)
//
// Calcul pipeline : deux rangees de registres (R1, R2, dans fp_addsub_pipe)
// coupent le calcul en 3 etages, et le registre de sortie out_reg joue le
// role du 3e registre. Chaque etage tient dans un cycle de 20 ns : il n'y a
// plus de contrainte multicycle. Le resultat est capture 3 fronts apres le
// start (latence de 3 cycles, 60 ns). Un bit "valid" avance avec le calcul :
//   front du start : start_q = 1 (le calcul entre dans l'etage 1)
//   front +1       : R1 (valid dans p1_valid)
//   front +2       : R2 (valid dans p2_valid = valid_out du coeur)
//   front +3       : out_reg et statut, done = 1
// Il remplace le compte a rebours de la version multicycle.
//
// Division : fp_div_iter ne demarre que si op = 11 ; son resultat arrive
// 30 fronts apres le start (voir fp_div_iter.sv). Les deux pipelines calculent
// aussi pendant ce temps, mais leur resultat est ignore. busy reste a 1
// pendant toute la division.
//
// Pendant un calcul (busy = 1, 3 cycles, 30 pour une division), les ecritures dans config 0 et
// config 1 restent ignorees, comme avant : l'interface ne change pas, et le
// choix de l'unite (cfg0[1:0], lu a la fin du calcul) reste celui de ce calcul. Le coeur pipeline, lui, accepterait un nouveau calcul a chaque
// cycle : chaque calcul y emporte sa propre configuration (sub, ftz).
//
// Utilisation typique (inchangee) :
//   (une fois) ecrire le mode dans addr 2 ;
//   ecrire A dans addr 0 ; ecrire load_a dans addr 1 ;
//   ecrire B dans addr 0 ; ecrire op|load_b|start dans addr 1 ;
//   lire addr 4 jusqu'a done = 1 ; lire le resultat en addr 3.
// =============================================================

`timescale 1ns/1ps

module fpu_top (
    input  logic        clk,     // horloge
    input  logic        reset,   // remise a zero (synchrone, active a 1)
    input  logic        we,      // write enable : 1 = ecriture
    input  logic [2:0]  addr,    // registre vise
    input  logic [31:0] wdata,   // donnee ecrite
    output logic [31:0] rdata    // donnee lue
);

    // ---------- Les adresses ----------
    localparam logic [2:0] ADDR_IN     = 3'd0,
                           ADDR_CFG0   = 3'd1,
                           ADDR_CFG1   = 3'd2,
                           ADDR_OUT    = 3'd3,
                           ADDR_STATUS = 3'd4;

    // ---------- Les registres ----------
    logic [31:0] in_reg;      // registre d'entree (32 bits)
    logic [7:0]  cfg0;        // config 0 : commande (8 bits)
    logic [7:0]  cfg1;        // config 1 : mode (8 bits)
    logic [31:0] out_reg;     // registre de sortie (32 bits)
    logic [4:0]  status_reg;  // statut : {flags[3:0], done}
    logic        divz_reg;    // statut bit 6 : division par zero
    logic [31:0] a_reg;       // operande A memorise
    logic [31:0] b_reg;       // operande B memorise
    logic        start_q;     // 1 pendant le cycle qui suit le start : le calcul entre dans l'etage 1
    logic        busy;        // un calcul est en cours

    // ---------- Les unites de calcul : deux pipelinees (3 etages), une iterative ----------
    logic        core_valid;  // le resultat d'un calcul sort de l'etage 3
    logic        core_busy;   // un calcul est dans R1 ou R2 (addition)
    logic [31:0] core_result; // addition / soustraction
    logic [3:0]  core_flags;
    logic        mul_valid, mul_busy;
    logic [31:0] mul_result;  // multiplication
    logic [3:0]  mul_flags;
    logic        div_valid, div_busy;
    logic [31:0] div_result;  // division
    logic [3:0]  div_flags;
    logic        div_zero;

    fp_addsub_pipe core (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (start_q),
        .a         (a_reg),
        .b         (b_reg),
        .sub       (cfg0[0]),
        .ftz       (cfg1[0]),
        .valid_out (core_valid),
        .busy      (core_busy),
        .result    (core_result),
        .flags     (core_flags)
    );

    fp_mul_pipe mulu (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (start_q),
        .a         (a_reg),
        .b         (b_reg),
        .ftz       (cfg1[0]),
        .valid_out (mul_valid),
        .busy      (mul_busy),
        .result    (mul_result),
        .flags     (mul_flags)
    );

    // Le diviseur ne demarre que pour une division : sinon il resterait occupe
    // 30 cycles apres chaque addition. cfg0 est ecrit au meme front que start_q.
    fp_div_iter divu (
        .clk       (clk),
        .reset     (reset),
        .valid_in  (start_q && (cfg0[1:0] == 2'b11)),
        .a         (a_reg),
        .b         (b_reg),
        .ftz       (cfg1[0]),
        .valid_out (div_valid),
        .busy      (div_busy),
        .result    (div_result),
        .flags     (div_flags),
        .div_zero  (div_zero)
    );

    // Decodage des ecritures dans les registres de configuration.
    // Pendant un calcul, elles sont ignorees (voir l'en-tete).
    logic wr_cfg0, wr_cfg1;
    assign busy    = start_q | core_busy | mul_busy | div_busy;
    assign wr_cfg0 = we && (addr == ADDR_CFG0) && !busy;
    assign wr_cfg1 = we && (addr == ADDR_CFG1) && !busy;

    // ---------- Logique sequentielle : tout se passe au front montant ----------
    always_ff @(posedge clk) begin
        if (reset) begin
            in_reg     <= 32'd0;
            cfg0       <= 8'd0;
            cfg1       <= 8'd0;        // mode IEEE par defaut
            out_reg    <= 32'd0;
            status_reg <= 5'd0;
            divz_reg   <= 1'b0;
            a_reg      <= 32'd0;
            b_reg      <= 32'd0;
            start_q    <= 1'b0;
        end else begin
            // Ecriture du registre d'entree (toujours autorisee :
            // on peut preparer l'operande suivant pendant un calcul)
            if (we && addr == ADDR_IN)
                in_reg <= wdata;

            // Ecriture du mode : il reste valable pour les calculs suivants
            if (wr_cfg1)
                cfg1 <= wdata[7:0];

            // Le start dure un cycle : le calcul entre dans le pipeline
            start_q <= wr_cfg0 && wdata[4];

            // Ecriture de la commande : on la memorise et on l'execute
            if (wr_cfg0) begin
                cfg0 <= wdata[7:0];
                if (wdata[2]) a_reg <= in_reg;          // load_a
                if (wdata[3]) b_reg <= in_reg;          // load_b
                if (wdata[4]) status_reg[0] <= 1'b0;    // start : done = 0 pendant le calcul
            end

            // Le calcul sort de l'etage 3 (3e front apres le start) :
            // on capture le resultat dans le registre de sortie.
            // Les deux unites ont la meme latence : on garde celle demandee.
            // (Pour une division, ce resultat est ignore : on attend le diviseur.)
            if (core_valid && cfg0[1:0] != 2'b11) begin
                case (cfg0[1:0])
                    2'b10: begin                        // multiplication
                        out_reg         <= mul_result;
                        status_reg[4:1] <= mul_flags;
                    end
                    default: begin                      // addition / soustraction
                        out_reg         <= core_result;
                        status_reg[4:1] <= core_flags;
                    end
                endcase
                divz_reg      <= 1'b0;                  // pas de division par zero
                status_reg[0] <= 1'b1;                  // done = 1
            end

            // La division sort du diviseur iteratif (30e front apres le start)
            if (div_valid) begin
                out_reg         <= div_result;
                status_reg[4:1] <= div_flags;
                divz_reg        <= div_zero;
                status_reg[0]   <= 1'b1;                // done = 1
            end
        end
    end

    // ---------- Lecture (combinatoire) : un multiplexeur selon l'adresse ----------
    always_comb begin
        case (addr)
            ADDR_IN:     rdata = in_reg;
            ADDR_CFG0:   rdata = {24'd0, cfg0};
            ADDR_CFG1:   rdata = {24'd0, cfg1};
            ADDR_OUT:    rdata = out_reg;
            ADDR_STATUS: rdata = {25'd0, divz_reg, busy, status_reg};
            default:     rdata = 32'd0;
        endcase
    end

endmodule
