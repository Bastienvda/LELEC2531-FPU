// =============================================================
// fp_mul_pipe_tb.sv - Testbench du multiplieur pipeline (fp_mul_pipe)
// LELEC2531 - Projet P3 FPU
//
// Les vecteurs (vecteurs_mul.hex : le nombre de calculs, puis pour chacun a, b, ftz,
// resultat, drapeaux) viennent du
// modele rtl_mul de fpu_model.py, lui-meme verifie contre un calcul exact
// independant (resultat ET drapeaux). Generer : python gen_vecteurs_mul.py
//
// Un NOUVEAU calcul entre dans le pipeline a chaque cycle pendant la premiere
// moitie ; ensuite valid_in a des trous. Les resultats sortent dans l'ordre :
// le j-ieme resultat sorti doit etre celui du j-ieme calcul entre.
// =============================================================
`timescale 1ns/1ps

module fp_mul_pipe_tb;
  localparam int NMAX = 40000;                  // taille maximale du fichier de vecteurs

  logic clk = 0; always #10 clk = ~clk;         // 50 MHz
  logic        reset = 1, valid_in = 0, ftz = 0;
  logic [31:0] a = 0, b = 0;
  logic        valid_out, busy;
  logic [31:0] result;
  logic [3:0]  flags;

  fp_mul_pipe dut (.clk(clk), .reset(reset), .valid_in(valid_in), .a(a), .b(b), .ftz(ftz),
                   .valid_out(valid_out), .busy(busy), .result(result), .flags(flags));

  logic [31:0] V [0:5*NMAX];                  // V[0] = nombre de calculs
  int nvec = 0, i = 0, j = 0, n_err = 0, cycles_pleins = 0;
  bit fin = 0;

  // Le resultat attendu pour le calcul en sortie (affiche dans les chronogrammes)
  logic [31:0] attendu;
  logic [3:0]  flags_attendus;
  assign attendu        = V[5*j+4];
  assign flags_attendus = V[5*j+5][3:0];

  initial begin
    $readmemh("vecteurs_mul.hex", V);
    nvec = V[0];
    repeat (2) @(negedge clk);
    reset = 0;
    while (i < nvec) begin                       // on pose les entrees au milieu du cycle
      @(negedge clk);
      valid_in = (i < nvec/2) ? 1'b1 : ($urandom_range(0, 9) < 7);
      if (valid_in) begin
        a = V[5*i+1]; b = V[5*i+2]; ftz = V[5*i+3][0];
        i++;
      end else begin
        a = $urandom; b = $urandom; ftz = $urandom_range(0, 1);   // entrees quelconques, a ignorer
      end
    end
    @(negedge clk); valid_in = 0;
    repeat (4) @(negedge clk);
    fin = 1;
  end

  // Verification sur le front descendant (sorties stables)
  always @(negedge clk) if (!reset && !fin) begin
    if (valid_out) begin
      if (result !== attendu || flags !== flags_attendus) begin
        n_err++;
        if (n_err <= 10)
          $display("ERREUR calcul %0d : %h x %h (ftz=%0d) = %h flags %b, attendu %h flags %b",
                   j, V[5*j+1], V[5*j+2], V[5*j+3][0], result, flags, attendu, flags_attendus);
      end
      j++;
    end
    if (valid_in && valid_out) cycles_pleins++;
  end

  initial begin
    wait (fin);
    $display("%0d vecteurs, %0d calculs entres, %0d sortis, %0d erreur(s)", nvec, i, j, n_err);
    $display("Debit : %0d cycles ou un calcul entre ET un autre sort", cycles_pleins);
    if (n_err == 0 && j == nvec) $display("MULTIPLICATION OK : identique au modele");
    else                          $display("MULTIPLICATION : ERREURS");
    $finish;
  end
endmodule
