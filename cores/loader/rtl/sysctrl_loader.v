// System control target (SPI target 0) of the MiSTle companion protocol, cut
// down to what the Pico needs from the loader core. Written for this project
// following the command set in MiSTeryNano's sysctrl.v and the Pico's
// sysctrl.c.
//
// Byte timing: a strobe delivers each byte after the target byte. The first has
// data_in_start set and is the command. What is put in data_out on one strobe
// is returned to the Pico during the following byte.
module sysctrl_loader #(
    parameter CONFIG_FILE = "config.hex"
) (
    input  wire       clk,
    input  wire       reset,

    input  wire       data_in_strobe,
    input  wire       data_in_start,
    input  wire [7:0] data_in,
    output reg  [7:0] data_out,

    output wire       int_out_n,      // to the Pico, low = something pending
    input  wire [7:0] int_in,         // bit 3: SD card
    output reg  [7:0] int_ack,

    output reg  [1:0] leds,
    output reg        config_read     // the Pico has read the core's config
);
    localparam CMD_STATUS = 8'd0, CMD_LEDS = 8'd1, CMD_BUTTONS = 8'd3,
               CMD_IRQ_CTRL = 8'd5, CMD_IRQ_SRC = 8'd6, CMD_PORT = 8'd7,
               CMD_CONFIG = 8'd8;

    // the XML the Pico reads to learn the core's name and menu, zero padded
    reg [7:0] config_rom [0:1023];
    initial $readmemh(CONFIG_FILE, config_rom);

    reg [9:0] rom_addr;
    reg [7:0] rom_data;
    always @(posedge clk) rom_data <= config_rom[rom_addr];

    reg [7:0] command;
    reg [3:0] state;
    reg       coldboot;       // set until the Pico has seen this fresh core
    reg       sys_int;

    assign int_out_n = !(int_in != 8'h00 || sys_int);

    always @(posedge clk) begin
        if (reset) begin
            command <= 8'hff;
            state <= 4'd0;
            data_out <= 8'h00;
            int_ack <= 8'h00;
            leds <= 2'b00;
            coldboot <= 1'b1;
            sys_int <= 1'b1;      // announce the power-on
            config_read <= 1'b0;
            rom_addr <= 10'd0;
        end else begin
            int_ack <= 8'h00;
            if (int_ack[0]) sys_int <= 1'b0;

            if (data_in_strobe) begin
                if (data_in_start) begin
                    command <= data_in;
                    state <= 4'd0;
                    rom_addr <= 10'd0;
                    data_out <= 8'h00;
                end else begin
                    if (state != 4'd15) state <= state + 4'd1;
                    data_out <= 8'h00;
                    case (command)
                        CMD_STATUS: begin
                            // magic bytes, then core id 0 (generic core)
                            if (state == 4'd0) data_out <= 8'h5c;
                            if (state == 4'd1) data_out <= 8'h42;
                        end
                        CMD_LEDS:
                            if (state == 4'd0) leds <= data_in[1:0];
                        CMD_BUTTONS: ;                    // none: always 0
                        CMD_IRQ_CTRL: begin
                            if (state == 4'd0) int_ack <= data_in;
                            data_out <= {int_in[7:1], sys_int};
                        end
                        CMD_IRQ_SRC: begin
                            data_out <= {7'd0, coldboot};
                            if (state == 4'd0) coldboot <= 1'b0;
                        end
                        CMD_PORT: ;                       // no serial ports
                        CMD_CONFIG: begin
                            data_out <= rom_data;
                            rom_addr <= rom_addr + 10'd1;
                            config_read <= 1'b1;
                        end
                        default: ;                        // ignored
                    endcase
                end
            end
        end
    end
endmodule
