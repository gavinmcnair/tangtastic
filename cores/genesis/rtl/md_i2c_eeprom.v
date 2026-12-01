// The serial (I2C) memory inside the Codemasters J-Cart cartridges.
// SPDX-License-Identifier: GPL-3.0-or-later. Written for this project; the
// wiring follows MAME's megadrive/jcart.cpp and Genesis_MiSTer, and was
// checked against the access routines in the games.
//
// Behaves as a 24C16: 2 KB, 16 byte write pages, block number in bits 3:1 of
// the device address. Micro Machines 2 has a 24C08, of which it uses the first
// four blocks, so one size serves both.
//
// The two lines change only when the console writes them (wr). A byte which has
// to be fetched or stored is asked for with mem_rd / mem_wr in the following
// clock; the caller holds the console's bus cycle until it has answered with
// mem_done, so the console cannot look at the data line too early. Writes are
// complete at once: a game's wait for the acknowledge succeeds first time.
module md_i2c_eeprom (
    input  wire        clk,
    input  wire        reset,

    input  wire        wr,          // the console sets both lines
    input  wire        scl_in,
    input  wire        sda_in,
    output wire        sda,         // the data line as the console reads it

    output reg         mem_rd,      // held until mem_done
    output reg         mem_wr,
    output reg  [10:0] mem_addr,
    output reg  [7:0]  mem_wdata,
    input  wire        mem_done,
    input  wire [7:0]  mem_rdata
);
    localparam [2:0] OFF   = 3'd0,  // waiting for a start condition
                     DEV   = 3'd1,  // receiving the device address
                     WADDR = 3'd2,  // receiving the word address
                     WRITE = 3'd3,  // receiving data
                     READ  = 3'd4;  // sending data

    reg [2:0]  mode;
    reg        scl, sdm;            // the lines as the console left them
    reg        sds;                 // our pull on the data line
    reg [3:0]  cnt;                 // rising clock edges in this byte, 0..9
    reg [7:0]  sr;
    reg [10:0] addr;
    reg        reading;             // the R/W bit of the device address
    reg        more;                // the console acknowledged a byte read

    assign sda = sdm & sds;

    wire start = scl & scl_in &  sdm & ~sda_in;
    wire stop  = scl & scl_in & ~sdm &  sda_in;
    wire rise  = ~scl &  scl_in;
    wire fall  =  scl & ~scl_in;

    always @(posedge clk) begin
        if (mem_done) begin
            if (mem_rd) begin
                sr <= mem_rdata;
                sds <= mem_rdata[7];
            end
            mem_rd <= 1'b0;
            mem_wr <= 1'b0;
        end

        if (wr) begin
            scl <= scl_in;
            sdm <= sda_in;
            if (start) begin
                mode <= DEV;
                cnt <= 4'd0;
                sds <= 1'b1;
            end else if (stop) begin
                mode <= OFF;
                sds <= 1'b1;
            end else if (mode != OFF && rise) begin
                cnt <= cnt + 4'd1;
                if (mode != READ && !cnt[3]) sr <= {sr[6:0], sda_in};
                if (mode == READ && cnt[3]) more <= ~sda_in;
            end else if (mode != OFF && fall) begin
                if (cnt == 4'd8) begin
                    // the byte is complete: acknowledge it, or let go so that
                    // the console can
                    sds <= mode == READ;
                    case (mode)
                        DEV:
                            if (sr[7:4] == 4'b1010) begin
                                addr[10:8] <= sr[3:1];
                                reading <= sr[0];
                            end else begin
                                mode <= OFF;
                                sds <= 1'b1;
                            end
                        WADDR:
                            addr[7:0] <= sr;
                        WRITE: begin
                            mem_wr <= 1'b1;
                            mem_addr <= addr;
                            mem_wdata <= sr;
                            addr[3:0] <= addr[3:0] + 4'd1;   // within the page
                        end
                        default: ;
                    endcase
                end else if (cnt == 4'd9) begin
                    // the acknowledge clock is over
                    cnt <= 4'd0;
                    sds <= 1'b1;
                    if ((mode == DEV && reading) || (mode == READ && more)) begin
                        mode <= READ;
                        mem_rd <= 1'b1;
                        mem_addr <= addr;
                        addr <= addr + 11'd1;
                    end else if (mode == DEV)
                        mode <= WADDR;
                    else if (mode == WADDR)
                        mode <= WRITE;
                    else if (mode == READ)
                        mode <= OFF;
                end else if (mode == READ && cnt != 4'd0) begin
                    sds <= sr[6];
                    sr <= {sr[6:0], 1'b1};
                end
            end
        end

        if (reset) begin
            mode <= OFF;
            scl <= 1'b1;
            sdm <= 1'b1;
            sds <= 1'b1;
            cnt <= 4'd0;
            sr <= 8'd0;
            addr <= 11'd0;
            reading <= 1'b0;
            more <= 1'b0;
            mem_rd <= 1'b0;
            mem_wr <= 1'b0;
            mem_addr <= 11'd0;
            mem_wdata <= 8'd0;
        end
    end
endmodule
