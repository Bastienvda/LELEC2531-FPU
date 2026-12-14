// =============================================================
// fp_div_iter_tb.sv - Testbench du diviseur iteratif (fp_div_iter)
// LELEC2531 - Projet P3 FPU
//
// Les vecteurs (vecteurs_div.hex : le nombre de calculs, puis pour chacun a, b, ftz,
// resultat, drapeaux) viennent du modele rtl_div de fpu_model.py, lui-meme verifie
// contre un calcul exact independant (resultat ET drapeaux). Generer : python gen_vecteurs_div.py
// Drapeaux attendus : bit 4 = div_zero, bits 3..0 = {invalid, overflow, underflow, inexact}.
//
// Un calcul a la fois (le diviseur n'est pas pipeline) : quand busy = 0, on pose
// valid_in pendant un cycle (parfois apres un cycle d'attente), puis on attend
// valid_out. PENDANT le calcul, valid_in fait des impulsions avec des entrees
// quelconques : le diviseur doit les ignorer (resultat inchange, un seul resultat
// par calcul). On mesure aussi la latence.
// =============================================================
`timescale 1ns/1ps

module fp_div_iter_tb;
  localparam int NMAX = 200000;                 // taille maximale du fichier de vecteurs

  logic clk = 0; always #10 clk = ~clk;         // 50 MHz
  logic        reset = 1, valid_in = 0, ftz = 0;
  logic [31:0] a = 0, b = 0;
  logic        valid_out, busy, div_zero;
  logic [31:0] result;
  logic [3:0]  flags;

  fp_div_iter dut (.clk(clk), .reset(reset), .valid_in(valid_in), .a(a), .b(b), .ftz(ftz),
                   .valid_out(valid_out), .busy(busy), .result(result), .flags(flags),
                   .div_zero(div_zero));

  logic [31:0] V [0:5*NMAX];                    // V[0] = nombre de calculs
  int nvec = 0, i = 0, j = 0, n_err = 0, n_parasites = 0;
  int cycle = 0, t_debut = 0, lat = 0, lat_min = 1000, lat_max = 0;
  bit fin = 0;

  // Le resultat attendu pour le calcul en cours (affiche dans les chronogrammes)
  logic [31:0] attendu;
  logic [4:0]  flags_attendus;
  assign attendu        = V[5*j+4];
  assign flags_attendus = V[5*j+5][4:0];

  always @(posedge clk) cycle++;

  initial begin
    $readmemh("vecteurs_div.hex", V);
    nvec = V[0];
    repeat (2) @(negedge clk);
    reset = 0;
    while (i < nvec) begin                       // on pose les entrees au milieu du cycle
      @(negedge clk);
      if (!busy && j == i) begin                 // diviseur libre, calcul precedent verifie
        if ($urandom_range(0, 3) == 0) begin     // parfois un cycle sans rien
          valid_in = 0;
          a = $urandom; b = $urandom; ftz = $urandom_range(0, 1);
        end else begin                           // le calcul suivant
          valid_in = 1;
          a = V[5*i+1]; b = V[5*i+2]; ftz = V[5*i+3][0];
          t_debut = cycle;
          i++;
        end
      end else begin                             // pendant le calcul : entrees quelconques,
        valid_in = ($urandom_range(0, 9) < 3);   // et des valid_in a ignorer
        if (valid_in) n_parasites++;
        a = $urandom; b = $urandom; ftz = $urandom_range(0, 1);
      end
    end
    wait (j == nvec);
    @(negedge clk); valid_in = 0;
    repeat (2) @(negedge clk);
    fin = 1;
  end

  // Verification sur le front descendant (sorties stables)
  always @(negedge clk) if (!reset && !fin) begin
    if (valid_out) begin
      lat = cycle - t_debut + 1;                 // du front du valid_in a celui de la capture
      if (lat < lat_min) lat_min = lat;
      if (lat > lat_max) lat_max = lat;
      if (j >= i) begin
        n_err++;
        $display("ERREUR : un resultat de trop (%h), aucun calcul en cours", result);
      end else if (result !== attendu || {div_zero, flags} !== flags_attendus) begin
        n_err++;
        if (n_err <= 10)
          $display("ERREUR calcul %0d : %h / %h (ftz=%0d) = %h flags %b, attendu %h flags %b",
                   j, V[5*j+1], V[5*j+2], V[5*j+3][0], result, {div_zero, flags},
                   attendu, flags_attendus);
      end
      j++;
    end
  end

  initial begin
    wait (fin);
    $display("%0d vecteurs, %0d calculs lances, %0d resultats, %0d erreur(s)", nvec, i, j, n_err);
    $display("%0d impulsions valid_in pendant un calcul (a ignorer)", n_parasites);
    $display("Latence : %0d a %0d cycles (du valid_in a la capture du resultat)", lat_min, lat_max);
    if (n_err == 0 && j == nvec) $display("DIVISION OK : identique au modele");
    else                          $display("DIVISION : ERREURS");
    $finish;
  end
endmodule
