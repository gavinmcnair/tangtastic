// When the machine runs.
//
//   power on -> SDRAM ready -> ROMs copied from flash -> Companion says run
//
// While the machine is held in hard reset nothing reads the SDRAM, and the
// core refreshes it only by using it, so refresh is switched on meanwhile (and
// off again some clocks before the machine is let go).
`default_nettype none
module bbc_control #(
    parameter [23:0] POWER_CLOCKS = 24'd480_000,   // 10 ms after the PLLs lock
    parameter [23:0] HOLD_CLOCKS = 24'd4_800_000   // 100 ms for a forced restart
) (
    input  wire clk,
    input  wire reset,              // PLLs not locked

    input  wire mem_ready,          // SDRAM controller initialised

    output reg  rom_start,
    input  wire rom_busy,
    input  wire rom_done,
    input  wire rom_ok,

    input  wire val_reset,          // Companion holds the machine
    input  wire reload,             // pulse: read the ROMs again
    input  wire button,             // board button S1
    input  wire media_changed,      // pulse: a card sized image was changed
    input  wire copro,              // changing it needs a restart
    input  wire autoboot,
    input  wire drive0_present,

    output reg  powerup_reset_n,
    output reg  hard_reset_n,
    output reg  refresh,            // let the SDRAM controller refresh itself
    output reg  shift_boot,         // pulse: the machine starts, boot the disc
    output wire [1:0] status        // 0 running or held, 1 loading ROMs, 2 none
);
    reg [23:0] power_count;
    reg [23:0] stretch;
    reg        want_load;
    reg [5:0]  settle;
    reg        copro_d;
    reg        button_a, button_s;

    assign status = want_load || rom_busy || !rom_done ? 2'd1 :
                    !rom_ok ? 2'd2 : 2'd0;

    wire held = !rom_done || !rom_ok || want_load || rom_busy || val_reset ||
                button_s || stretch != 24'd0;

    always @(posedge clk) begin
        button_a <= button;
        button_s <= button_a;
    end

    always @(posedge clk) begin
        rom_start <= 1'b0;
        shift_boot <= 1'b0;
        if (reset) begin
            power_count <= 24'd0;
            powerup_reset_n <= 1'b0;
            hard_reset_n <= 1'b0;
            refresh <= 1'b0;
            stretch <= 24'd0;
            want_load <= 1'b1;
            settle <= 6'd0;
            copro_d <= 1'b0;
        end else begin
            copro_d <= copro;

            if (power_count != POWER_CLOCKS) power_count <= power_count + 24'd1;
            else powerup_reset_n <= 1'b1;

            if (stretch != 24'd0) stretch <= stretch - 24'd1;
            if (media_changed || copro != copro_d) stretch <= HOLD_CLOCKS;
            if (reload) want_load <= 1'b1;

            if (held) begin
                hard_reset_n <= 1'b0;
                if (rom_busy || want_load) begin
                    // no refresh while the ROMs are written (writing refreshes)
                    // and a clear run up to the start of it
                    if (refresh) begin
                        refresh <= 1'b0;
                        settle <= 6'd0;
                    end else if (want_load && !rom_busy && mem_ready &&
                                 powerup_reset_n) begin
                        settle <= settle + 6'd1;
                        if (settle == 6'd63) begin
                            rom_start <= 1'b1;
                            want_load <= 1'b0;
                            settle <= 6'd0;
                        end
                    end
                end else if (hard_reset_n) begin
                    settle <= 6'd0;
                end else if (settle != 6'd63)
                    settle <= settle + 6'd1;
                else
                    refresh <= mem_ready;
            end else if (!hard_reset_n) begin
                if (refresh) begin
                    refresh <= 1'b0;
                    settle <= 6'd0;
                end else if (settle != 6'd63)
                    settle <= settle + 6'd1;
                else begin
                    hard_reset_n <= 1'b1;
                    settle <= 6'd0;
                    shift_boot <= autoboot && drive0_present;
                end
            end
        end
    end
endmodule
`default_nettype wire
