//=======================================================
//  Démo SPI : Raspberry Pi <-> DE0-Nano, SANS processeur
//
//  Le Pi est le maître SPI, le FPGA l'esclave (module spi_slave du Lab 5,
//  réutilisé tel quel). Un seul registre (adresse 0) dans chaque sens :
//
//   - Le Pi ÉCRIT le registre 0  -> les 8 bits de poids faible s'affichent
//                                    sur les LEDs.
//   - Le Pi LIT le registre 0    -> le FPGA renvoie un mot de 32 bits :
//        [31:16]  signature 0xCAFE  (preuve que ça vient bien du FPGA)
//        [15:14]  00
//        [13:12]  boutons KEY1, KEY0 (1 = appuyé)
//        [11:8]   interrupteurs SW3..SW0
//        [7:0]    valeur des LEDs + 1  (le FPGA "calcule")
//
//  Même nom de module et mêmes ports que le top-level du Lab 5 : le .qsf
//  (assignation des pins) et le .stp (SignalTap) du Lab 5 restent valables.
//=======================================================

module MyDE0_Nano(

//////////// CLOCK //////////
input logic 		          		CLOCK_50,

//////////// LED //////////
output logic		     [7:0]		LED,

//////////// KEY //////////
input logic 		     [1:0]		KEY,

//////////// SW //////////
input logic 		     [3:0]		SW,

//////////// SDRAM //////////
output logic		    [12:0]		DRAM_ADDR,
output logic		     [1:0]		DRAM_BA,
output logic		          		DRAM_CAS_N,
output logic		          		DRAM_CKE,
output logic		          		DRAM_CLK,
output logic		          		DRAM_CS_N,
inout logic 		    [15:0]		DRAM_DQ,
output logic		     [1:0]		DRAM_DQM,
output logic		          		DRAM_RAS_N,
output logic		          		DRAM_WE_N,

//////////// EPCS //////////
output logic		          		EPCS_ASDO,
input logic 		          		EPCS_DATA0,
output logic		          		EPCS_DCLK,
output logic		          		EPCS_NCSO,

//////////// Accelerometer and EEPROM //////////
output logic		          		G_SENSOR_CS_N,
input logic 		          		G_SENSOR_INT,
output logic		          		I2C_SCLK,
inout logic 		          		I2C_SDAT,

//////////// ADC //////////
output logic		          		ADC_CS_N,
output logic		          		ADC_SADDR,
output logic		          		ADC_SCLK,
input logic 		          		ADC_SDAT,

//////////// 2x13 GPIO Header //////////
inout logic 		    [12:0]		GPIO_2,
input logic 		     [2:0]		GPIO_2_IN,

//////////// GPIO_0, GPIO_0 connect to GPIO Default //////////
inout logic 		    [33:0]		GPIO_0_PI,
input logic 		     [1:0]		GPIO_0_PI_IN,

//////////// GPIO_1, GPIO_1 connect to GPIO Default //////////
inout logic 		    [33:0]		GPIO_1,
input logic 		     [1:0]		GPIO_1_IN
);

//=======================================================
//  Les 4 fils du SPI (mêmes broches que dans les labos)
//=======================================================

	logic spi_clk, spi_cs, spi_mosi, spi_miso;

	assign spi_clk  = GPIO_0_PI[11];	// SCLK = pin 16 du connecteur
	assign spi_cs   = GPIO_0_PI[9];	// CE0  = pin 14
	assign spi_mosi = GPIO_0_PI[15];	// MOSI = pin 20

	// MISO : le FPGA ne pilote la ligne que quand le Pi l'a sélectionné (CS = 0)
	assign GPIO_0_PI[13] = spi_cs ? 1'bz : spi_miso;	// MISO = pin 18

//=======================================================
//  L'esclave SPI du Lab 5, utilisé comme une "boîte noire"
//  Côté FPGA, il se comporte comme une petite mémoire :
//    Data_Read  = ce que le Pi a écrit à l'adresse demandée
//    Data_Write = ce que le Pi lira à l'adresse demandée
//  Ici on travaille toujours à l'adresse 0.
//=======================================================

	logic [31:0] from_pi, to_pi;

	spi_slave spi_slave_instance(
		.SPI_CLK    (spi_clk),
		.SPI_CS     (spi_cs),
		.SPI_MOSI   (spi_mosi),
		.SPI_MISO   (spi_miso),
		.Data_WE    (1'b1),       // on met à jour la réponse à chaque cycle d'horloge
		.Data_Addr  (32'h0),      // registre 0
		.Data_Write (to_pi),
		.Data_Read  (from_pi),
		.Clk        (CLOCK_50)
	);

//=======================================================
//  Pi -> FPGA : les LEDs affichent ce que le Pi a écrit
//=======================================================

	logic [7:0] led_reg;

	always_ff @(posedge CLOCK_50)
		led_reg <= from_pi[7:0];

	assign LED = led_reg;

//=======================================================
//  FPGA -> Pi : la réponse que le Pi lira
//  (les boutons KEY sont actifs à l'état bas sur la DE0-Nano, d'où le ~)
//=======================================================

	assign to_pi = {16'hCAFE, 2'b00, ~KEY, SW, led_reg + 8'd1};

endmodule
