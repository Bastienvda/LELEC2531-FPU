// =============================================================
// tb_systeme.sv - Banc de test du systeme complet (etape 4)
// LELEC2531 - Projet P3 FPU
//
// Un "Pi" virtuel (maitre SPI, mode 0) joue le protocole du README :
//   1. au lancement : lire la case 2 (dernier ticket traite) ;
//   2. ecrire A, B, config 0, config 1, puis le ticket suivant EN DERNIER ;
//   3. relire la case 2 jusqu'a y trouver ce ticket ;
//   4. lire le resultat (case 0) et le statut (case 1).
// Le processeur execute asm/fpu_service.s (MyProgram_Pipelined.hex).
// Les valeurs attendues (vecteurs.hex) viennent de fpu/fpu_model.py.
//
// Scenarios : 100 operations ; relance du script sans reset ; 50 operations ;
// reset du processeur en cours de route ; 40 operations ; 10 operations a 8 MHz.
// Lancer avec run.do (ModelSim) depuis system/sim.
// =============================================================
`timescale 1ns/1ps

module tb_systeme;
  logic clk = 0; always #10 clk = ~clk;        // CLOCK_50
  logic sclk = 0, cs = 1, mosi = 0, rst = 0;   // les fils du Pi
  wire [33:0] gpio0; wire [33:0] gpio1; wire [12:0] gpio2; wire [7:0] led;
  assign gpio0[11] = sclk;                     // SCLK = GPIO_0_PI[11]
  assign gpio0[9]  = cs;                       // CE0  = GPIO_0_PI[9]
  assign gpio0[15] = mosi;                     // MOSI = GPIO_0_PI[15]
  assign gpio0[1]  = rst;                      // reset du processeur (BCM19)
  wire   miso = gpio0[13];                     // MISO = GPIO_0_PI[13]
  wire [15:0] dq; wire sdat;

  MyDE0_Nano dut(.CLOCK_50(clk), .LED(led), .KEY(2'b11), .SW(4'b0),
    .DRAM_ADDR(), .DRAM_BA(), .DRAM_CAS_N(), .DRAM_CKE(), .DRAM_CLK(), .DRAM_CS_N(), .DRAM_DQ(dq),
    .DRAM_DQM(), .DRAM_RAS_N(), .DRAM_WE_N(), .EPCS_ASDO(), .EPCS_DATA0(1'b0), .EPCS_DCLK(), .EPCS_NCSO(),
    .G_SENSOR_CS_N(), .G_SENSOR_INT(1'b0), .I2C_SCLK(), .I2C_SDAT(sdat), .ADC_CS_N(), .ADC_SADDR(),
    .ADC_SCLK(), .ADC_SDAT(1'b0), .GPIO_2(gpio2), .GPIO_2_IN(3'b0), .GPIO_0_PI(gpio0), .GPIO_0_PI_IN(2'b0),
    .GPIO_1(gpio1), .GPIO_1_IN(2'b0));

  // ---------- Une trame SPI de 40 bits (comme spidev.xfer2 avec 5 octets) ----------
  int hp = 125;                                 // demi-periode de SCLK en ns (125 ns = 4 MHz)
  task automatic xfer(input logic [39:0] tx, output logic [39:0] rx);
    cs = 0; #(hp);
    for (int i = 39; i >= 0; i--) begin
      mosi = tx[i]; #(hp);                      // le Pi pose le bit...
      sclk = 1; rx[i] = miso; #(hp);            // ...front montant : chacun lit le bit de l'autre
      sclk = 0;
    end
    #(hp); cs = 1; #(2*hp);
  endtask
  task automatic spi_write(input logic [3:0] k, input logic [31:0] d);   // [0x80 | k, d3, d2, d1, d0]
    logic [39:0] rx; xfer({4'h8, k, d}, rx);
  endtask
  task automatic spi_read(input logic [3:0] k, output logic [31:0] d);   // [k, 0, 0, 0, 0]
    logic [39:0] rx; xfer({4'h0, k, 32'h0}, rx); d = rx[31:0];
  endtask

  // ---------- Le protocole, cote Pi ----------
  logic [31:0] ticket;                          // dernier ticket envoye
  task automatic synchro();                     // au lancement du script
    spi_read(2, ticket);
  endtask
  task automatic operation(input logic [31:0] a, b, op, mode,
                           output logic [31:0] res, st, output bit ok);
    logic [31:0] echo; int n;
    ticket = ticket + 1;
    spi_write(0, a); spi_write(1, b);           // les donnees 32 bits
    spi_write(2, op); spi_write(3, mode);       // les deux registres de configuration
    spi_write(4, ticket);                       // le ticket EN DERNIER
    n = 0;
    do begin spi_read(2, echo); n++; end while (echo !== ticket && n < 50);
    ok = (echo === ticket);
    if (ok) begin spi_read(0, res); spi_read(1, st); end
  endtask

  // ---------- Vecteurs et verification ----------
  logic [31:0] V[0:1199];                       // 200 x {a, b, op, mode, resultat, statut}
  int err = 0, nb = 0;
  task automatic serie(input int de, input int a);
    logic [31:0] res, st; bit ok;
    for (int i = de; i < a; i++) begin
      operation(V[6*i], V[6*i+1], V[6*i+2], V[6*i+3], res, st, ok);
      nb++;
      if (!ok || res !== V[6*i+4] || st !== V[6*i+5]) begin
        err++;
        if (err <= 10)
          $display("ERREUR vecteur %0d : a=%h b=%h op=%0d mode=%0d -> %h statut %h (attendu %h statut %h)%s",
                   i, V[6*i], V[6*i+1], V[6*i+2], V[6*i+3], res, st, V[6*i+4], V[6*i+5],
                   ok ? "" : " PAS DE REPONSE");
      end
    end
  endtask
  task automatic pulse_reset(); rst = 1; #200; rst = 0; #1000; endtask

  // ---------- Etat du FPGA juste apres sa configuration ----------
  // Dans le FPGA, les memoires valent 0 apres la configuration. En simulation 4 etats
  // (ModelSim), une memoire jamais ecrite vaut X. Deux memoires comptent ici :
  //  - la ROM du programme au-dela de la derniere instruction : apres chaque branchement,
  //    le processeur y va chercher 2 instructions (annulees ensuite, mais decodees) ;
  //  - la case 4 de la boite aux lettres (ticket), que le programme lit au demarrage.
  // Laissees a X, elles feraient entrer un X dans les drapeaux puis dans le PC.
  // (Verilator, qui ne connait que 0 et 1, met tout a 0 et ne voit pas ce piege.)
  initial begin
    #1;                                         // apres le $readmemh de imem (temps 0)
    for (int i = 0; i < 256; i++)
      if ($isunknown(dut.imem.RAM[i])) dut.imem.RAM[i] = 32'd0;
  end
  task automatic configuration_fpga();
    rst = 1;                                    // processeur tenu en reset
    #1000;                                      // CS au repos (haut) : la machine d'etats SPI
                                                // se cale sur son etat de depart S0
    spi_write(4, 32'd0);                        // case 4 a 0, comme apres la configuration
    #200; rst = 0; #1000;
  endtask

  // Instant du premier calcul du FPU, pour zoomer dessus dans les chronogrammes
  bit premier = 1;
  always @(posedge dut.fpu.busy)
    if (premier && !rst) begin                  // pas pendant un reset
      premier = 0;
      $display("Premier calcul du FPU a t = %0d ns. Pour le voir : wave zoom range %0dns %0dns",
               $time, $time - 400, $time + 400);
    end

  initial begin
    realtime t0; logic [31:0] e;
    $readmemh("vecteurs.hex", V);
    configuration_fpga();                       // la carte vient d'etre programmee
    pulse_reset();                              // le script commence par un reset
    synchro();
    $display("Synchro au lancement : dernier ticket traite = %0d", ticket);

    t0 = $realtime;
    serie(0, 100);
    $display("100 operations a 4 MHz : %0.1f us par operation", ($realtime - t0) / 1000.0 / 100);

    e = ticket; synchro();                      // relance du script SANS reset
    if (ticket !== e) begin err++; $display("ERREUR relance : echo %0d, attendu %0d", ticket, e); end
    else $display("Relance du script sans reset : echo = %0d, OK", ticket);
    serie(100, 150);

    e = ticket; pulse_reset(); synchro();       // reset du processeur en cours de route
    if (ticket !== e) begin err++; $display("ERREUR apres reset : echo %0d, attendu %0d", ticket, e); end
    else $display("Reset en cours de route : echo = %0d, vieille requete ignoree, OK", ticket);
    serie(150, 190);

    hp = 62;                                    // les 10 dernieres a 8 MHz
    serie(190, 200);

    if (led !== ticket[7:0]) begin err++; $display("ERREUR LEDs = %h, attendu %h", led, ticket[7:0]); end
    $display("%0d operations, %0d erreur(s), dernier ticket %0d, LEDs %b", nb, err, ticket, led);
    if (err == 0) $display("ETAPE 4 : SYSTEME OK");
    else          $display("ETAPE 4 : ERREURS");
    $finish;
  end
endmodule
