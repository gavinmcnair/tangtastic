// The console's and the cartridge controller's access to the one SDRAM
// channel. Written for this project; the CPU side (one byte cached per client,
// WAIT held until it is there) follows the arrangement of the Nano 20K SMSTang
// fork's sms_nano_memory.sv.
//
// ROM is at 0x000000 (up to 4 MB), save RAM at 0x400000 (32 KB).
//
// The console has priority. The Z80 is held with cpu_wait_n until its byte is
// there; at 64.8 MHz a read is normally done before the Z80 looks, so no wait
// states are inserted.
module sms_memory (
    input  wire        clk,
    input  wire        reset,
    input  wire        running,        // the console is out of reset

    input  wire [21:0] rom_mask,
    input  wire        rom_rd,
    input  wire [21:0] rom_addr,
    output reg  [7:0]  rom_data,
    input  wire        save_rd,
    input  wire        save_we,
    input  wire [14:0] save_addr,
    input  wire [7:0]  save_din,
    output reg  [7:0]  save_dout,
    output reg         cpu_wait_n,
    output reg         save_written,   // pulse
    output reg  [5:0]  save_written_sector,

    // cartridge controller; hold valid and the payload until ack
    input  wire        ld_valid,
    input  wire        ld_wr,
    input  wire [22:0] ld_addr,
    input  wire [7:0]  ld_wdata,
    output reg         ld_ack,
    output reg  [7:0]  ld_rdata,

    // sms_nano_sdram.sv: request toggle, payload held until ack
    input  wire        ram_ready,
    output reg         req,
    output reg         wr,
    output reg  [22:0] addr,
    output reg  [7:0]  din,
    input  wire        ack,
    input  wire [7:0]  dout
);
    localparam [2:0] NONE = 3'd0, ROM = 3'd1, SAVER = 3'd2, SAVEW = 3'd3,
                     LOADER = 3'd4;
    reg [2:0]  job;
    reg        rom_cached, save_cached, wrote;
    reg [21:0] rom_tag, job_rom;
    reg [14:0] save_tag, job_save;

    wire [21:0] masked = rom_addr & rom_mask;
    wire need_rom  = rom_rd && !save_rd && !save_we &&
                     (!rom_cached || rom_tag != masked);
    wire need_save = save_rd && (!save_cached || save_tag != save_addr);
    wire need_write = save_we && !wrote;

    // Registered to shorten the path from the mapper registers into the Z80.
    // A clock late does not matter: the Z80 changes its address and strobes
    // only on its clock enable and looks at WAIT on a later one, never less
    // than 14 clocks on.
    always @(posedge clk)
        cpu_wait_n <= running && !need_rom && !need_save && !need_write &&
                      job != SAVEW;

    always @(posedge clk) begin
        ld_ack <= 1'b0;
        save_written <= 1'b0;
        if (!save_we) wrote <= 1'b0;

        if (job != NONE && req == ack) begin
            case (job)
                ROM: begin
                    rom_data <= dout;
                    rom_tag <= job_rom;
                    rom_cached <= 1'b1;
                end
                SAVER: begin
                    save_dout <= dout;
                    save_tag <= job_save;
                    save_cached <= 1'b1;
                end
                SAVEW: begin
                    save_dout <= din;
                    save_tag <= job_save;
                    save_cached <= 1'b1;
                    wrote <= 1'b1;
                    save_written <= 1'b1;
                    save_written_sector <= job_save[14:9];
                end
                default: begin
                    ld_ack <= 1'b1;
                    ld_rdata <= dout;
                end
            endcase
            job <= NONE;
        end else if (job == NONE && req == ack && ram_ready) begin
            if (running && need_write) begin
                addr <= {8'h80, save_addr}; din <= save_din; wr <= 1'b1;
                job_save <= save_addr; job <= SAVEW; req <= !req;
            end else if (running && need_save) begin
                addr <= {8'h80, save_addr}; wr <= 1'b0;
                job_save <= save_addr; job <= SAVER; req <= !req;
            end else if (running && need_rom) begin
                addr <= {1'b0, masked}; wr <= 1'b0;
                job_rom <= masked; job <= ROM; req <= !req;
            end else if (ld_valid && !ld_ack) begin
                addr <= ld_addr; din <= ld_wdata; wr <= ld_wr;
                job <= LOADER; req <= !req;
            end
        end

        // memory contents change only while the console is stopped
        if (!running) begin
            rom_cached <= 1'b0;
            save_cached <= 1'b0;
        end

        if (reset) begin
            req <= 1'b0; wr <= 1'b0; addr <= 23'd0; din <= 8'd0; job <= NONE;
            rom_cached <= 1'b0; save_cached <= 1'b0; wrote <= 1'b0;
            rom_tag <= 22'd0; save_tag <= 15'd0; job_rom <= 22'd0; job_save <= 15'd0;
            rom_data <= 8'd0; save_dout <= 8'd0; ld_ack <= 1'b0; ld_rdata <= 8'd0;
            save_written <= 1'b0; save_written_sector <= 6'd0;
        end
    end
endmodule
