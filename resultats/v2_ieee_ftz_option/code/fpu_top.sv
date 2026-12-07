// =============================================================
// fpu_top.sv - Enveloppe sequentielle du FPU (interface imposee)
// LELEC2531 - Projet P3 FPU
//
// Contient les registres demandes par l'enonce :
//   - 1 registre d'entree de 32 bits
//   - 2 registres de configuration de 8 bits
//   - 1 registre de sortie de 32 bits
// + deux registres internes A et B qui memorisent les operandes.
// Le calcul lui-meme est fait par fp_addsub (combinatoire, inchange).
//
// Carte des adresses (addr) :
//   0 : registre d'entree   (lecture / ecriture)
//   1 : config 0 = commandes (lecture / ecriture)
//         [1:0] op     : 00 = A + B, 01 = A - B
//                        10 = mul, 11 = div (pas encore implementes -> NaN + invalid)
//         [2]   load_a : recopier le registre d'entree dans A
//         [3]   load_b : recopier le registre d'entree dans B
//         [4]   start  : lancer le calcul (avec les A et B a jour)
//         [5]   ftz    : 1 = flush-to-zero, 0 = denormalises IEEE (par defaut)
//         [7:6] reserves
//   2 : config 1 = statut   (lecture seule)
//         [0]   done   : le resultat est pret
//         [4:1] flags  : {invalid, overflow, underflow, inexact}
//         [7:5] reserves
//   3 : registre de sortie  (lecture seule)
//
// Utilisation typique :
//   ecrire A dans addr 0 ; ecrire load_a dans addr 1 ;
//   ecrire B dans addr 0 ; ecrire op|load_b|start dans addr 1 ;
//   lire addr 2 jusqu'a done = 1 ; lire le resultat en addr 3.
// =============================================================

`timescale 1ns/1ps

module fpu_top (
    input  logic        clk,     // horloge
    input  logic        reset,   // remise a zero (synchrone, active a 1)
    input  logic        we,      // write enable : 1 = ecriture
    input  logic [1:0]  addr,    // registre vise
    input  logic [31:0] wdata,   // donnee ecrite
    output logic [31:0] rdata    // donnee lue
);

    // ---------- Les registres ----------
    logic [31:0] in_reg;     // registre d'entree (32 bits)
    logic [7:0]  cfg0;       // config 0 : commandes (8 bits)
    logic [7:0]  cfg1;       // config 1 : statut (8 bits)
    logic [31:0] out_reg;    // registre de sortie (32 bits)
    logic [31:0] a_reg;      // operande A memorise
    logic [31:0] b_reg;      // operande B memorise
    logic        pending;    // un calcul a ete demande au cycle precedent

    // ---------- Le coeur de calcul (combinatoire) ----------
    logic [31:0] core_result;
    logic [3:0]  core_flags;

    fp_addsub core (
        .a      (a_reg),
        .b      (b_reg),
        .sub    (cfg0[0]),
        .ftz    (cfg0[5]),
        .result (core_result),
        .flags  (core_flags)
    );

    // Decodage d'une ecriture dans config 0
    logic wr_cfg0;
    assign wr_cfg0 = we && (addr == 2'd1);

    // ---------- Logique sequentielle : tout se passe au front montant ----------
    always_ff @(posedge clk) begin
        if (reset) begin
            in_reg  <= 32'd0;
            cfg0    <= 8'd0;
            cfg1    <= 8'd0;
            out_reg <= 32'd0;
            a_reg   <= 32'd0;
            b_reg   <= 32'd0;
            pending <= 1'b0;
        end else begin
            // Ecriture du registre d'entree
            if (we && addr == 2'd0)
                in_reg <= wdata;

            // Ecriture de config 0 : on memorise la commande et on l'execute
            if (wr_cfg0) begin
                cfg0 <= wdata[7:0];
                if (wdata[2]) a_reg <= in_reg;          // load_a
                if (wdata[3]) b_reg <= in_reg;          // load_b
                if (wdata[4]) begin                     // start
                    pending <= 1'b1;
                    cfg1[0] <= 1'b0;                    // done = 0 pendant le calcul
                end
            end

            // Cycle suivant le start : A et B sont a jour, le resultat est pret.
            // On le capture dans le registre de sortie.
            if (pending) begin
                pending <= 1'b0;
                if (cfg0[1]) begin                      // mul / div : pas encore la
                    out_reg   <= 32'h7FC00000;          // NaN
                    cfg1[4:1] <= 4'b1000;               // invalid
                end else begin
                    out_reg   <= core_result;
                    cfg1[4:1] <= core_flags;
                end
                cfg1[0] <= 1'b1;                        // done = 1
            end
        end
    end

    // ---------- Lecture (combinatoire) : un multiplexeur selon l'adresse ----------
    always_comb begin
        case (addr)
            2'd0:    rdata = in_reg;
            2'd1:    rdata = {24'd0, cfg0};
            2'd2:    rdata = {24'd0, cfg1};
            default: rdata = out_reg;
        endcase
    end

endmodule