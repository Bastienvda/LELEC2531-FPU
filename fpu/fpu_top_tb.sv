// =============================================================
// fpu_top_tb.sv - Testbench de fpu_top (le FPU avec ses registres)
// Le testbench joue le role du processeur : il fabrique l'horloge,
// ecrit dans les registres et lit les resultats, comme le fera le
// processeur en phase 2 avec des STR / LDR.
// Interface : addr sur 3 bits ; config 0 = commande, config 1 = mode,
// statut en lecture seule a l'adresse 4 (voir fpu_top.sv).
// =============================================================

`timescale 1ns/1ps

module fpu_top_tb;

    // ---------- 1. Les fils du banc de test ----------
    logic        clk, reset, we;
    logic [2:0]  addr;
    logic [31:0] wdata, rdata;

    int n_ok = 0, n_err = 0;

    // Adresses et commandes (pour rendre les tests lisibles)
    localparam logic [2:0] ADDR_IN = 3'd0, ADDR_CFG0 = 3'd1, ADDR_CFG1 = 3'd2,
                           ADDR_OUT = 3'd3, ADDR_STATUS = 3'd4;
    // config 0 = commande
    localparam logic [7:0] OP_ADD = 8'h00, OP_SUB = 8'h01, OP_MUL = 8'h02,
                           LOAD_A = 8'h04, LOAD_B = 8'h08, START = 8'h10;
    // config 1 = mode
    localparam logic [7:0] MODE_IEEE = 8'h00, MODE_FTZ = 8'h01;

    // ---------- 2. Le circuit teste ----------
    fpu_top dut (
        .clk   (clk),
        .reset (reset),
        .we    (we),
        .addr  (addr),
        .wdata (wdata),
        .rdata (rdata)
    );

    // ---------- 3. L'horloge : periode 20 ns = 50 MHz (comme la DE0-Nano) ----------
    initial clk = 0;
    always #10 clk = ~clk;

    // ---------- 4. Procedures qui imitent le processeur ----------
    // Ecriture : on prepare les signaux sur le front descendant,
    // le registre les capture au front montant suivant.
    task automatic write_reg(input logic [2:0] ad, input logic [31:0] d);
        @(negedge clk);
        we = 1; addr = ad; wdata = d;
        @(negedge clk);
        we = 0;
    endtask

    // Lecture : on place l'adresse et on lit rdata
    task automatic read_reg(input logic [2:0] ad, output logic [31:0] d);
        @(negedge clk);
        we = 0; addr = ad;
        #1 d = rdata;
    endtask

    // Une operation complete : charger A, charger B + start, attendre, lire
    task automatic fpu_op(input logic [31:0] ta, tb_, input logic [7:0] op,
                          input logic [31:0] expected, input logic [3:0] exp_flags);
        logic [31:0] status, res;
        write_reg(ADDR_IN,   ta);
        write_reg(ADDR_CFG0, LOAD_A);
        write_reg(ADDR_IN,   tb_);
        write_reg(ADDR_CFG0, op | LOAD_B | START);
        // On attend que done passe a 1 (comme le ferait le processeur)
        do read_reg(ADDR_STATUS, status); while (status[0] == 1'b0);
        read_reg(ADDR_OUT, res);
        if (res === expected && status[4:1] === exp_flags) begin
            n_ok++;
            $display("OK     : %h %s %h = %h  flags=%b", ta, op[0] ? "-" : "+", tb_, res, status[4:1]);
        end else begin
            n_err++;
            $display("ERREUR : %h %s %h = %h flags=%b (attendu %h flags=%b)",
                     ta, op[0] ? "-" : "+", tb_, res, status[4:1], expected, exp_flags);
        end
    endtask

    // ---------- 5. Le scenario de test ----------
    initial begin
        // Remise a zero pendant 2 cycles
        we = 0; addr = 0; wdata = 0; reset = 1;
        repeat (2) @(negedge clk);
        reset = 0;

        // --- Cas de base ---
        fpu_op(32'h3FC00000, 32'h3E800000, OP_ADD, 32'h3FE00000, 4'b0000); // 1.5 + 0.25
        fpu_op(32'h3E800000, 32'h3FC00000, OP_ADD, 32'h3FE00000, 4'b0000); // 0.25 + 1.5
        fpu_op(32'h3FC00000, 32'h3E800000, OP_SUB, 32'h3FA00000, 4'b0000); // 1.5 - 0.25
        fpu_op(32'h3FC00000, 32'h3FC00000, OP_ADD, 32'h40400000, 4'b0000); // 1.5 + 1.5
        fpu_op(32'h3FA00000, 32'h3FC00000, OP_SUB, 32'hBE800000, 4'b0000); // 1.25 - 1.5

        // --- Arrondi ---
        fpu_op(32'h3F800000, 32'h33C00000, OP_ADD, 32'h3F800001, 4'b0001);
        fpu_op(32'h3F800000, 32'h33800000, OP_ADD, 32'h3F800000, 4'b0001);
        fpu_op(32'h3F800001, 32'h33800000, OP_ADD, 32'h3F800002, 4'b0001);
        fpu_op(32'h3F800000, 32'h33C00000, OP_SUB, 32'h3F7FFFFE, 4'b0001);
        fpu_op(32'h3F800000, 32'h33000000, OP_SUB, 32'h3F800000, 4'b0001);
        fpu_op(32'h3FFFFFFF, 32'h33800000, OP_ADD, 32'h40000000, 4'b0001);
        fpu_op(32'h3DCCCCCD, 32'h3E4CCCCD, OP_ADD, 32'h3E99999A, 4'b0001); // 0.1 + 0.2

        // --- Cas speciaux ---
        fpu_op(32'h3FC00000, 32'h3FC00000, OP_SUB, 32'h00000000, 4'b0000); // 1.5 - 1.5
        fpu_op(32'h80000000, 32'h00000000, OP_ADD, 32'h00000000, 4'b0000); // -0 + 0
        fpu_op(32'h80000000, 32'h00000000, OP_SUB, 32'h80000000, 4'b0000); // -0 - 0
        fpu_op(32'h7F7FFFFF, 32'h7F7FFFFF, OP_ADD, 32'h7F800000, 4'b0101); // overflow
        fpu_op(32'h7F800000, 32'h3F800000, OP_ADD, 32'h7F800000, 4'b0000); // inf + 1
        fpu_op(32'h7F800000, 32'h7F800000, OP_SUB, 32'h7FC00000, 4'b1000); // inf - inf
        fpu_op(32'hFF800000, 32'h7F800000, OP_SUB, 32'hFF800000, 4'b0000); // -inf - inf
        fpu_op(32'h7FC00000, 32'h3F800000, OP_ADD, 32'h7FC00000, 4'b0000); // NaN + 1

        // --- Denormalises, mode IEEE (par defaut) ---
        fpu_op(32'h00800000, 32'h00400000, OP_ADD, 32'h00C00000, 4'b0000); // normal min + denormal
        fpu_op(32'h00C00000, 32'h00800000, OP_SUB, 32'h00400000, 4'b0000); // resultat denormal
        fpu_op(32'h00000001, 32'h00000001, OP_ADD, 32'h00000002, 4'b0000); // plus petits denormaux
        fpu_op(32'h00400000, 32'h00400000, OP_ADD, 32'h00800000, 4'b0000); // denormal + denormal = normal
        fpu_op(32'h00800001, 32'h00800000, OP_SUB, 32'h00000001, 4'b0000); // x != y => x - y != 0
        fpu_op(32'h80000005, 32'h00000003, OP_ADD, 32'h80000002, 4'b0000); // signes differents
        fpu_op(32'h3F800000, 32'h00000001, OP_ADD, 32'h3F800000, 4'b0001); // 1 + denormal : arrondi

        // --- Les memes cas en mode flush-to-zero ---
        // Le mode s'ecrit UNE fois dans config 1 et reste valable pour les calculs suivants.
        write_reg(ADDR_CFG1, MODE_FTZ);
        fpu_op(32'h00C00000, 32'h00800000, OP_SUB, 32'h00000000, 4'b0011); // -> 0, underflow
        fpu_op(32'h00800001, 32'h00800000, OP_SUB, 32'h00000000, 4'b0011); // x != y mais x - y = 0 !
        fpu_op(32'h3F800000, 32'h00000001, OP_ADD, 32'h3F800000, 4'b0000); // denormal ignore
        fpu_op(32'h00400000, 32'h00400000, OP_ADD, 32'h00000000, 4'b0000); // 0 + 0
        write_reg(ADDR_CFG1, MODE_IEEE);                                   // retour au mode IEEE

        // --- Interface : operation non implementee (mul) -> NaN + invalid ---
        fpu_op(32'h3FC00000, 32'h3E800000, OP_MUL, 32'h7FC00000, 4'b1000);

        // --- Interface : pendant un calcul, config 0 est protegee ---
        // On lance 1.5 + 0.25, puis, aux deux fronts SUIVANTS (pendant le calcul),
        // on ecrit un nouveau B (2.0) dans l'entree et on essaie de relancer
        // une soustraction. Cette commande doit etre ignoree : resultat = 1.75.
        begin
            logic [31:0] st, res;
            write_reg(ADDR_IN,   32'h3FC00000);            // A = 1.5
            write_reg(ADDR_CFG0, LOAD_A);
            write_reg(ADDR_IN,   32'h3E800000);            // B = 0.25
            // Trois ecritures sur trois fronts consecutifs :
            @(negedge clk); we = 1; addr = ADDR_CFG0; wdata = OP_ADD | LOAD_B | START; // front 1 : start
            @(negedge clk);         addr = ADDR_IN;   wdata = 32'h40000000;            // front 2 : in_reg = 2.0 (autorise)
            @(negedge clk);         addr = ADDR_CFG0; wdata = OP_SUB | LOAD_B | START; // front 3 : INTERDIT -> ignore
            @(negedge clk); we = 0;
            do read_reg(ADDR_STATUS, st); while (st[0] == 1'b0);
            read_reg(ADDR_OUT, res);
            if (res === 32'h3FE00000) begin
                n_ok++;
                $display("OK     : commande pendant le calcul ignoree, resultat = %h", res);
            end else begin
                n_err++;
                $display("ERREUR : commande pendant le calcul prise en compte, resultat = %h (attendu 3fe00000)", res);
            end
        end

        // --- Interface : pendant un calcul, config 1 (le mode) est protege aussi ---
        // Calcul en mode IEEE dont le resultat est denormal (0x00400000).
        // Au front suivant le start, on essaie de passer en flush-to-zero :
        // l'ecriture doit etre ignoree (resultat 0x00400000, mode relu = IEEE).
        begin
            logic [31:0] st, res, mode;
            write_reg(ADDR_IN,   32'h00C00000);            // A
            write_reg(ADDR_CFG0, LOAD_A);
            write_reg(ADDR_IN,   32'h00800000);            // B
            @(negedge clk); we = 1; addr = ADDR_CFG0; wdata = OP_SUB | LOAD_B | START; // front 1 : start
            @(negedge clk);         addr = ADDR_CFG1; wdata = MODE_FTZ;                // front 2 : INTERDIT -> ignore
            @(negedge clk); we = 0;
            do read_reg(ADDR_STATUS, st); while (st[0] == 1'b0);
            read_reg(ADDR_OUT, res);
            read_reg(ADDR_CFG1, mode);
            if (res === 32'h00400000 && mode === {24'd0, MODE_IEEE}) begin
                n_ok++;
                $display("OK     : mode pendant le calcul ignore, resultat = %h, mode = %h", res, mode[7:0]);
            end else begin
                n_err++;
                $display("ERREUR : mode pendant le calcul pris en compte, resultat = %h (attendu 00400000), mode = %h (attendu 00)",
                         res, mode[7:0]);
            end
        end

        // --- Interface : le mode se relit, et le bit busy du statut est correct ---
        begin
            logic [31:0] mode, st_pendant, st_apres;
            write_reg(ADDR_CFG1, MODE_FTZ);
            read_reg(ADDR_CFG1, mode);                     // relecture du mode
            write_reg(ADDR_CFG1, MODE_IEEE);
            write_reg(ADDR_IN,   32'h3FC00000);
            write_reg(ADDR_CFG0, LOAD_A);
            write_reg(ADDR_IN,   32'h3E800000);
            write_reg(ADDR_CFG0, OP_ADD | LOAD_B | START);
            read_reg(ADDR_STATUS, st_pendant);             // juste apres le start : busy = 1, done = 0
            do read_reg(ADDR_STATUS, st_apres); while (st_apres[0] == 1'b0);   // a la fin : busy = 0, done = 1
            if (mode === {24'd0, MODE_FTZ} && st_pendant[5] === 1'b1 && st_pendant[0] === 1'b0
                && st_apres[5] === 1'b0) begin
                n_ok++;
                $display("OK     : mode relu = %h, statut pendant = %b, apres = %b (bit 5 = busy, bit 0 = done)",
                         mode[7:0], st_pendant[5:0], st_apres[5:0]);
            end else begin
                n_err++;
                $display("ERREUR : mode relu = %h (attendu 01), statut pendant = %b (attendu 1xxxx0), apres = %b (attendu 0xxxx1)",
                         mode[7:0], st_pendant[5:0], st_apres[5:0]);
            end
        end

        // --- Interface : les adresses 5 a 7 ne sont pas utilisees et se lisent a 0 ---
        begin
            logic [31:0] v5, v6, v7;
            read_reg(3'd5, v5); read_reg(3'd6, v6); read_reg(3'd7, v7);
            if (v5 === 32'd0 && v6 === 32'd0 && v7 === 32'd0) begin
                n_ok++;
                $display("OK     : adresses 5 a 7 lues a 0");
            end else begin
                n_err++;
                $display("ERREUR : adresses 5 a 7 = %h %h %h (attendu 0)", v5, v6, v7);
            end
        end

        $display("--------------------------------------------");
        $display("Bilan : %0d OK, %0d ERREUR(S)", n_ok, n_err);
        $stop;
    end

endmodule