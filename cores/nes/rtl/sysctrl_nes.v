// System control target (SPI target 0) of the MiSTle companion protocol for
// the NES core. Based on this project's loader/rtl/sysctrl_loader.v (proven on
// the board), with the settings of config/nes.xml and the S1/S2 buttons.
//
// Byte timing: a strobe delivers each byte after the target byte. The first has
// data_in_start set and is the command. What is put in data_out on one strobe
// is returned to the Pico during the following byte.
module sysctrl_nes #(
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

    input  wire [1:0] buttons,        // [0] S2 (reset), [1] S1 / menu

    // settings, ids as in config/nes.xml; the values here are the XML defaults
    output reg        set_reset,      // R: hold the console in reset
    output reg        set_pal,        // N
    output reg        set_swap_ab,    // B
    output reg        set_turbo,      // U
    output reg        set_pad_menu,   // M
    output reg        set_autosave,   // A
    output reg [1:0]  set_volume,     // V: 3 full ... 0 off
    output reg        set_save_now,   // W: rising edge writes the save RAM
    output reg [1:0]  set_screen,     // Z: picture size 0 1280x720 ... 3 800x480

    output reg        config_read     // the Pico has read the core's config
);
    localparam CMD_STATUS = 8'd0, CMD_BUTTONS = 8'd3, CMD_SET = 8'd4,
               CMD_IRQ_CTRL = 8'd5, CMD_IRQ_SRC = 8'd6, CMD_CONFIG = 8'd8;

    // the XML the Pico reads to learn the core's name and menu, zero padded
    reg [7:0] config_rom [0:2047];
    initial $readmemh(CONFIG_FILE, config_rom);

    reg [10:0] rom_addr;
    reg [7:0]  rom_data;
    always @(posedge clk) rom_data <= config_rom[rom_addr];

    reg [7:0] command;
    reg [3:0] state;
    reg [7:0] id;
    reg       coldboot;       // set until the Pico has seen this fresh core
    reg       sys_int;

    reg [1:0] buttons_d, buttons_d2, buttons_seen;
    reg       buttons_irq_enable;

    assign int_out_n = !(int_in != 8'h00 || sys_int);

    always @(posedge clk) begin
        buttons_d <= buttons;
        buttons_d2 <= buttons_d;
        if (reset) begin
            command <= 8'hff;
            state <= 4'd0;
            id <= 8'h00;
            data_out <= 8'h00;
            int_ack <= 8'h00;
            coldboot <= 1'b1;
            sys_int <= 1'b1;      // announce the power-on
            config_read <= 1'b0;
            rom_addr <= 11'd0;
            buttons_irq_enable <= 1'b1;
            buttons_seen <= 2'b00;
            set_reset <= 1'b1;    // in reset until the Pico says otherwise
            set_pal <= 1'b0;
            set_swap_ab <= 1'b0;
            set_turbo <= 1'b1;
            set_pad_menu <= 1'b1;
            set_autosave <= 1'b1;
            set_volume <= 2'd3;
            set_save_now <= 1'b0;
            set_screen <= 2'd0;
        end else begin
            int_ack <= 8'h00;
            if (int_ack[0]) sys_int <= 1'b0;

            // a change of the buttons raises the interrupt once; the next one
            // waits until the Pico has read them
            if (buttons_irq_enable && buttons_d2 != buttons_seen) begin
                sys_int <= 1'b1;
                buttons_seen <= buttons_d2;
                buttons_irq_enable <= 1'b0;
            end

            if (data_in_strobe) begin
                if (data_in_start) begin
                    command <= data_in;
                    state <= 4'd0;
                    rom_addr <= 11'd0;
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
                        CMD_BUTTONS: begin
                            data_out <= {6'd0, buttons_d2};
                            if (state == 4'd0) begin
                                buttons_seen <= buttons_d2;
                                buttons_irq_enable <= 1'b1;
                            end
                        end
                        CMD_SET: begin
                            if (state == 4'd0) id <= data_in;
                            if (state == 4'd1) begin
                                case (id)
                                    "R": set_reset    <= data_in[0];
                                    "N": set_pal      <= data_in[0];
                                    "B": set_swap_ab  <= data_in[0];
                                    "U": set_turbo    <= data_in[0];
                                    "M": set_pad_menu <= data_in[0];
                                    "A": set_autosave <= data_in[0];
                                    "V": set_volume   <= data_in[1:0];
                                    "W": set_save_now <= data_in[0];
                                    "Z": set_screen   <= data_in[1:0];
                                    default: ;
                                endcase
                            end
                        end
                        CMD_IRQ_CTRL: begin
                            if (state == 4'd0) int_ack <= data_in;
                            data_out <= {int_in[7:1], sys_int};
                        end
                        CMD_IRQ_SRC: begin
                            // bit 0: cold boot, bit 2: buttons changed
                            data_out <= {5'd0, !buttons_irq_enable, 1'b0, coldboot};
                            if (state == 4'd0) coldboot <= 1'b0;
                        end
                        CMD_CONFIG: begin
                            data_out <= rom_data;
                            rom_addr <= rom_addr + 11'd1;
                            config_read <= 1'b1;
                        end
                        default: ;
                    endcase
                end
            end
        end
    end
endmodule
