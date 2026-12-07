// =============================================================
// fp_addsub_tb.sv - Testbench de fp_addsub
// Le testbench n'est PAS synthetise : il n'existe qu'en simulation.
// Il joue le role du "reste du systeme" : il fournit les entrees
// et verifie la sortie.
// =============================================================

`timescale 1ns/1ps

module fp_addsub_tb;

    // ---------- 1. Les fils du banc de test ----------
    logic [31:0] a, b, result;
    logic        sub;
    logic [3:0]  flags;   // {invalid, overflow, underflow, inexact}

    // ---------- 2. Le circuit teste ----------
    fp_addsub dut (
        .a      (a),
        .b      (b),
        .sub    (sub),
        .ftz    (1'b1),      // ces tests ont ete ecrits pour le mode flush-to-zero
        .result (result),
        .flags  (flags)
    );

    // ---------- 3. Procedure de test reutilisable ----------
    // Applique un test, attend, et compare au resultat attendu
    task automatic check(input logic [31:0] ta, tb_, input logic tsub,
                         input logic [31:0] expected);
        a = ta; b = tb_; sub = tsub;
        #10;
        if (result === expected)
            $display("OK     : %h %s %h = %h", ta, tsub ? "-" : "+", tb_, result);
        else
            $display("ERREUR : %h %s %h = %h (attendu %h)",
                     ta, tsub ? "-" : "+", tb_, result, expected);
    endtask

    // Variante qui verifie aussi les drapeaux
    task automatic check_f(input logic [31:0] ta, tb_, input logic tsub,
                           input logic [31:0] expected, input logic [3:0] exp_flags);
        a = ta; b = tb_; sub = tsub;
        #10;
        if (result === expected && flags === exp_flags)
            $display("OK     : %h %s %h = %h  flags=%b", ta, tsub ? "-" : "+", tb_, result, flags);
        else
            $display("ERREUR : %h %s %h = %h flags=%b (attendu %h flags=%b)",
                     ta, tsub ? "-" : "+", tb_, result, flags, expected, exp_flags);
    endtask

    // ---------- 4. Le scenario de test ----------
    initial begin
        check(32'h3FC00000, 32'h3E800000, 1'b0, 32'h3FE00000); // 1.5 + 0.25 = 1.75
        check(32'h3E800000, 32'h3FC00000, 1'b0, 32'h3FE00000); // 0.25 + 1.5 = 1.75
        check(32'h3FC00000, 32'h3E800000, 1'b1, 32'h3FA00000); // 1.5 - 0.25 = 1.25
        check(32'h3FC00000, 32'h3FC00000, 1'b0, 32'h40400000); // 1.5 + 1.5  = 3
        check(32'h3FA00000, 32'h3FC00000, 1'b1, 32'hBE800000); // 1.25 - 1.5 = -0.25

        // --- Tests d'arrondi (resultats attendus calcules en float32 par Python) ---
        // 1 + 1.5*2^-24 : G=1, S=1 -> au-dessus de 1/2, on monte
        check(32'h3F800000, 32'h33C00000, 1'b0, 32'h3F800001);
        // 1 + 2^-24 : G=1, R=S=0 -> egalite, dernier bit pair -> on garde
        check(32'h3F800000, 32'h33800000, 1'b0, 32'h3F800000);
        // (1 + 2^-23) + 2^-24 : egalite, dernier bit impair -> on monte (vers le pair)
        check(32'h3F800001, 32'h33800000, 1'b0, 32'h3F800002);
        // 1 - 1.5*2^-24 : soustraction + decalage a gauche (R remplace G)
        check(32'h3F800000, 32'h33C00000, 1'b1, 32'h3F7FFFFE);
        // 1 - 2^-25 : le resultat exact est a egale distance -> pair = 1.0
        check(32'h3F800000, 32'h33000000, 1'b1, 32'h3F800000);
        // 1.99999988 + 2^-24 : l'arrondi deborde -> 2.0 (renormalisation)
        check(32'h3FFFFFFF, 32'h33800000, 1'b0, 32'h40000000);
        // 0.1 + 0.2 : le classique
        check(32'h3DCCCCCD, 32'h3E4CCCCD, 1'b0, 32'h3E99999A);

        // --- Cas speciaux (flags = {invalid, overflow, underflow, inexact}) ---
        check_f(32'h3FC00000, 32'h3FC00000, 1'b1, 32'h00000000, 4'b0000); // 1.5 - 1.5 = +0
        check_f(32'h80000000, 32'h00000000, 1'b0, 32'h00000000, 4'b0000); // -0 + 0 = +0
        check_f(32'h80000000, 32'h00000000, 1'b1, 32'h80000000, 4'b0000); // -0 - 0 = -0
        check_f(32'h7F7FFFFF, 32'h7F7FFFFF, 1'b0, 32'h7F800000, 4'b0101); // max + max = +inf (overflow)
        check_f(32'h00C00000, 32'h00800000, 1'b1, 32'h00000000, 4'b0011); // resultat denormal -> 0 (underflow)
        check_f(32'h3F800000, 32'h00000001, 1'b0, 32'h3F800000, 4'b0000); // 1 + denormal (flush) = 1
        check_f(32'h7F800000, 32'h3F800000, 1'b0, 32'h7F800000, 4'b0000); // inf + 1 = inf
        check_f(32'h7F800000, 32'h7F800000, 1'b1, 32'h7FC00000, 4'b1000); // inf - inf = NaN (invalid)
        check_f(32'hFF800000, 32'h7F800000, 1'b1, 32'hFF800000, 4'b0000); // -inf - inf = -inf
        check_f(32'h7FC00000, 32'h3F800000, 1'b0, 32'h7FC00000, 4'b0000); // NaN + 1 = NaN
        check_f(32'h3DCCCCCD, 32'h3E4CCCCD, 1'b0, 32'h3E99999A, 4'b0001); // 0.1 + 0.2 : inexact
        $stop;
    end

endmodule