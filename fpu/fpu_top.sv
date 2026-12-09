// =============================================================
// fpu_top.sv - Enveloppe sequentielle du FPU (interface imposee)
// LELEC2531 - Projet P3 FPU
//
// Contient les registres demandes par l'enonce :
//   - 1 registre d'entree de 32 bits
//   - 2 registres de configuration de 8 bits (ecrits par le Pi / le processeur)
//   - 1 registre de sortie de 32 bits
// + un registre de statut (lecture seule) et deux registres internes A et B
// qui memorisent les operandes.
// Le calcul lui-meme est fait par fp_addsub (combinatoire, inchange).
//
// Les deux registres de configuration ont des roles distincts :
//   - config 0 = COMMANDE : ce qu'il faut faire maintenant (charger A ou B,
//                           choisir l'operation, lancer le calcul) ;
//   - config 1 = MODE     : comment calculer (flush-to-zero ou IEEE). Le mode
//                           reste valable pour tous les calculs suivants.
//
// Carte des adresses (addr, 3 bits) :
//   0 : registre d'entree   (lecture / ecriture)
//   1 : config 0 = commande (lecture / ecriture)
//         [1:0] op     : 00 = A + B, 01 = A - B
//                        10 = mul, 11 = div (pas encore implementes -> NaN + invalid)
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
//   5 a 7 : non utilisees (lues a 0)
//
// Calcul multicycle : le coeur fp_addsub a besoin d'environ 28,5 ns, plus
// qu'une periode de 20 ns (50 MHz). On lui laisse donc LATENCY = 2 cycles
// (40 ns) : le resultat est capture 2 fronts apres le start.
// Pendant le calcul, les ecritures dans config 0 ET config 1 sont IGNOREES :
// A, B, l'operation et le mode ne peuvent pas changer tant que busy = 1.
// C'est ce qui rend valide la contrainte multicycle declaree dans le .sdc.
//
// Utilisation typique :
//   (une fois) ecrire le mode dans addr 2 ;
//   ecrire A dans addr 0 ; ecrire load_a dans addr 1 ;
//   ecrire B dans addr 0 ; ecrire op|load_b|start dans addr 1 ;
//   lire addr 4 jusqu'a done = 1 ; lire le resultat en addr 3.
// =============================================================

`timescale 1ns/1ps

module fpu_top #(
    parameter int LATENCY = 2    // nombre de cycles laisses au calcul (1 a 3)
) (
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
    logic [31:0] a_reg;       // operande A memorise
    logic [31:0] b_reg;       // operande B memorise
    logic [1:0]  cnt;         // compte a rebours du calcul (0 = au repos)
    logic        busy;        // un calcul est en cours
    localparam logic [1:0] LAT = LATENCY;   // LATENCY sur 2 bits (1 a 3)

    // ---------- Le coeur de calcul (combinatoire) ----------
    logic [31:0] core_result;
    logic [3:0]  core_flags;

    fp_addsub core (
        .a      (a_reg),
        .b      (b_reg),
        .sub    (cfg0[0]),
        .ftz    (cfg1[0]),
        .result (core_result),
        .flags  (core_flags)
    );

    // Decodage des ecritures dans les registres de configuration.
    // Pendant un calcul, elles sont ignorees (voir l'en-tete).
    logic wr_cfg0, wr_cfg1;
    assign busy    = (cnt != 2'd0);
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
            a_reg      <= 32'd0;
            b_reg      <= 32'd0;
            cnt        <= 2'd0;
        end else begin
            // Ecriture du registre d'entree (toujours autorisee :
            // on peut preparer l'operande suivant pendant un calcul)
            if (we && addr == ADDR_IN)
                in_reg <= wdata;

            // Ecriture du mode : il reste valable pour les calculs suivants
            if (wr_cfg1)
                cfg1 <= wdata[7:0];

            // Ecriture de la commande : on la memorise et on l'execute
            if (wr_cfg0) begin
                cfg0 <= wdata[7:0];
                if (wdata[2]) a_reg <= in_reg;          // load_a
                if (wdata[3]) b_reg <= in_reg;          // load_b
                if (wdata[4]) begin                     // start
                    cnt           <= LAT;               // lance le compte a rebours
                    status_reg[0] <= 1'b0;              // done = 0 pendant le calcul
                end
            end

            // Compte a rebours : a chaque front, on decremente.
            // Les fronts intermediaires ne capturent rien : on laisse au signal
            // le temps de traverser fp_addsub.
            if (busy)
                cnt <= cnt - 2'd1;

            // Dernier front du calcul (LATENCY fronts apres le start) :
            // le resultat est stable, on le capture dans le registre de sortie.
            if (cnt == 2'd1) begin
                if (cfg0[1]) begin                      // mul / div : pas encore la
                    out_reg         <= 32'h7FC00000;    // NaN
                    status_reg[4:1] <= 4'b1000;         // invalid
                end else begin
                    out_reg         <= core_result;
                    status_reg[4:1] <= core_flags;
                end
                status_reg[0] <= 1'b1;                  // done = 1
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
            ADDR_STATUS: rdata = {26'd0, busy, status_reg};
            default:     rdata = 32'd0;
        endcase
    end

endmodule
