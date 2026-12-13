// =============================================================
// fp_addsub_pipe_tb.sv - Testbench du coeur pipeline (fp_addsub_pipe)
// LELEC2531 - Projet P3 FPU
//
// Un NOUVEAU calcul entre dans le pipeline a chaque cycle (ou presque : le
// bit valid_in a parfois des trous, pour tester qu'il avance bien avec le
// calcul). Chaque resultat est compare, bit a bit et drapeaux compris, a
// celui du coeur combinatoire fp_addsub (deja valide : 36 tests, 400 000
// comparaisons au modele Python, 10 000 operations sur la carte).
// C'est un test d'equivalence : le pipeline ne doit rien changer au calcul,
// seulement le moment ou le resultat sort (2 fronts plus tard).
//
// Les operandes favorisent les cas difficiles : exposants extremes (0 :
// zeros et denormalises ; 255 : infinis et NaN), exposants voisins
// (soustractions qui annulent beaucoup de bits), mantisses nulles.
// =============================================================
`timescale 1ns/1ps

module fp_addsub_pipe_tb;
  localparam int N = 100000;                    // nombre de cycles de test

  logic clk = 0; always #10 clk = ~clk;         // 50 MHz
  logic        reset = 1, valid_in = 0, sub = 0, ftz = 0;
  logic [31:0] a = 0, b = 0;
  logic        valid_out, busy;
  logic [31:0] result, ref_result;
  logic [3:0]  flags, ref_flags;

  fp_addsub_pipe dut (.clk(clk), .reset(reset), .valid_in(valid_in), .a(a), .b(b),
                      .sub(sub), .ftz(ftz), .valid_out(valid_out), .busy(busy),
                      .result(result), .flags(flags));
  fp_addsub      ref_comb (.a(a), .b(b), .sub(sub), .ftz(ftz),
                           .result(ref_result), .flags(ref_flags));

  // Le "pipeline attendu" : les reponses du coeur combinatoire, retardees de 2 fronts
  logic        e1_v, e2_v;
  logic [31:0] e1_r, e2_r;
  logic [3:0]  e1_f, e2_f;
  always @(posedge clk) begin
    e1_v <= reset ? 1'b0 : valid_in;  e1_r <= ref_result;  e1_f <= ref_flags;
    e2_v <= reset ? 1'b0 : e1_v;      e2_r <= e1_r;        e2_f <= e1_f;
  end

  // Operande aleatoire qui favorise les cas difficiles
  function automatic logic [31:0] operande();
    logic [7:0] e;
    int c = $urandom_range(0, 99);
    if      (c < 12) e = 8'd0;
    else if (c < 20) e = 8'd255;
    else if (c < 26) e = 8'($urandom_range(1, 3));
    else if (c < 32) e = 8'($urandom_range(252, 254));
    else             e = 8'($urandom_range(0, 255));
    return {1'($urandom_range(0, 1)), e, ($urandom_range(0, 9) == 0) ? 23'd0 : 23'($urandom)};
  endfunction

  int n_valides = 0, n_sorties = 0, n_err = 0, cycles_pleins = 0;
  bit fin = 0;

  // On pose les entrees sur le front descendant, au milieu du cycle
  initial begin
    repeat (2) @(negedge clk);
    reset = 0;
    for (int i = 0; i < N; i++) begin
      @(negedge clk);
      a = operande();
      b = operande();
      if ($urandom_range(0, 3) == 0)            // exposants voisins : grosses annulations
        b[30:23] = 8'(a[30:23] + $urandom_range(0, 2) - 1);
      sub = $urandom_range(0, 1);
      ftz = $urandom_range(0, 1);
      valid_in = (i < N/2) ? 1'b1 : ($urandom_range(0, 9) < 7);   // moitie en continu, puis avec des trous
      if (valid_in) n_valides++;
    end
    @(negedge clk); valid_in = 0;
    repeat (4) @(negedge clk);
    fin = 1;
  end

  // Verification, aussi sur le front descendant (les sorties sont stables)
  always @(negedge clk) if (!reset && !fin) begin
    if (valid_out !== e2_v) begin
      n_err++;
      if (n_err <= 10) $display("ERREUR t=%0t : valid_out = %b, attendu %b", $time, valid_out, e2_v);
    end else if (e2_v) begin
      n_sorties++;
      if (result !== e2_r || flags !== e2_f) begin
        n_err++;
        if (n_err <= 10) $display("ERREUR t=%0t : resultat %h flags %b, attendu %h flags %b",
                                  $time, result, flags, e2_r, e2_f);
      end
    end
    if (valid_in && valid_out) cycles_pleins++;
  end

  initial begin
    wait (fin);
    $display("%0d calculs entres, %0d sortis, %0d erreur(s)", n_valides, n_sorties, n_err);
    $display("Debit : pendant la phase continue, un resultat sort a chaque cycle (%0d cycles ou un calcul entre ET un autre sort)",
             cycles_pleins);
    if (n_err == 0 && n_sorties == n_valides) $display("PIPELINE OK : identique au coeur combinatoire");
    else                                       $display("PIPELINE : ERREURS");
    $finish;
  end
endmodule
