// System control target (SPI target 0) of the MiSTle companion protocol for the
// Game Boy core: identification, config XML (gzip), interrupts, board buttons
// and the variables set from the Companion's menu (config.xml).
//
// Written for this project, after loader/rtl/sysctrl_loader.v and the command
// set in MiSTeryNano's sysctrl.v and the Pico's sysctrl.c.
//
// Byte timing: a strobe delivers each byte after the target byte. The first has
// data_in_start set and is the command. What is put in data_out on one strobe
// is returned to the Pico during the following byte.
module sysctrl_gb #(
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

    input  wire [1:0] buttons,        // bit 0: reset button, bit 1: menu button

    output reg        config_read,    // the Pico has read the core's config
    output reg        pico_ready,     // the Pico has set "R" at least once

    // variables from config.xml; the reset values are its defaults
    output reg        v_reset,        // R
    output reg  [1:0] v_model,        // M: 0 auto, 1 GB, 2 GBC
    output reg        v_fastboot,     // F
    output reg  [2:0] v_palette,      // P
    output reg        v_rawcolour,    // C
    output reg  [1:0] v_filter,       // D
    output reg  [1:0] v_screen,       // Z
    output reg  [2:0] v_volume,       // V
    output reg        v_swapab,       // B
    output reg        v_menupause,    // U
    output reg        v_autosave,     // A
    output reg        v_padmenu,      // O
    output reg        v_savenow       // W
);
    localparam CMD_STATUS = 8'd0, CMD_BUTTONS = 8'd3, CMD_SETVAL = 8'd4,
               CMD_IRQ_CTRL = 8'd5, CMD_IRQ_SRC = 8'd6, CMD_CONFIG = 8'd8;

    // gzip of config.xml (tools/make_config.py), zero padded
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

    reg [1:0] buttons_s1, buttons_s2, buttons_seen;
    reg       button_irq_armed;

    assign int_out_n = !(int_in != 8'h00 || sys_int);

    always @(posedge clk) begin
        buttons_s1 <= buttons;
        buttons_s2 <= buttons_s1;
        if (reset) begin
            command <= 8'hff;
            state <= 4'd0;
            id <= 8'h00;
            data_out <= 8'h00;
            int_ack <= 8'h00;
            coldboot <= 1'b1;
            sys_int <= 1'b1;      // announce the power-on
            config_read <= 1'b0;
            pico_ready <= 1'b0;
            rom_addr <= 11'd0;
            buttons_seen <= 2'b00;
            button_irq_armed <= 1'b1;
            v_reset <= 1'b1;
            v_model <= 2'd0;
            v_fastboot <= 1'b0;
            v_palette <= 3'd0;
            v_rawcolour <= 1'b0;
            v_filter <= 2'd0;
            v_screen <= 2'd0;
            v_volume <= 3'd4;
            v_swapab <= 1'b0;
            v_menupause <= 1'b1;
            v_autosave <= 1'b1;
            v_padmenu <= 1'b1;
            v_savenow <= 1'b0;
        end else begin
            int_ack <= 8'h00;
            if (int_ack[0]) sys_int <= 1'b0;

            // a change of the buttons raises the system interrupt once, until
            // the Pico reads their state
            if (button_irq_armed && buttons_s2 != buttons_seen) begin
                sys_int <= 1'b1;
                button_irq_armed <= 1'b0;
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
                            data_out <= {6'd0, buttons_s2};
                            buttons_seen <= buttons_s2;
                            button_irq_armed <= 1'b1;
                        end
                        CMD_SETVAL: begin
                            if (state == 4'd0) id <= data_in;
                            if (state == 4'd1) case (id)
                                "R": begin v_reset <= data_in[0]; pico_ready <= 1'b1; end
                                "M": v_model <= data_in[1:0];
                                "F": v_fastboot <= data_in[0];
                                "P": v_palette <= data_in[2:0];
                                "C": v_rawcolour <= data_in[0];
                                "D": v_filter <= data_in[1:0];
                                "Z": v_screen <= data_in[1:0];
                                "V": v_volume <= data_in[2:0];
                                "B": v_swapab <= data_in[0];
                                "U": v_menupause <= data_in[0];
                                "A": v_autosave <= data_in[0];
                                "O": v_padmenu <= data_in[0];
                                "W": v_savenow <= data_in[0];
                                default: ;
                            endcase
                        end
                        CMD_IRQ_CTRL: begin
                            if (state == 4'd0) int_ack <= data_in;
                            data_out <= {int_in[7:1], sys_int};
                        end
                        CMD_IRQ_SRC: begin
                            // bit 0 cold boot, bit 2 buttons changed
                            data_out <= {5'd0, !button_irq_armed, 1'b0, coldboot};
                            if (state == 4'd0) coldboot <= 1'b0;
                        end
                        CMD_CONFIG: begin
                            data_out <= rom_data;
                            rom_addr <= rom_addr + 11'd1;
                            config_read <= 1'b1;
                        end
                        default: ;                        // ignored
                    endcase
                end
            end
        end
    end
endmodule
