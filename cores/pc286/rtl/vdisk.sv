// The disks of the 286 machine: up to four image files on the SD card, mounted by
// the system menu or the loader, as a sector device on four I/O ports. The BIOS
// (bios/disk.asm) is its only user.
//
//   0E0h  data: a read gives the next byte of the sector buffer, a write puts one there
//   0E1h  write: 0 = start of the buffer again; 1 = read the sector; 2 = write it
//         read:  bit 7 busy, bit 6 the chosen drive has an image, bit 5 that image
//                was put there or taken away since the PC's last reset, bit 0 the
//                last command failed (no image, sector past its end, image gone)
//   0E2h  write: the sector number, four bytes, low one first
//         read:  the size of the chosen drive's image in sectors, four bytes, low first
//   0E3h  write: choose the drive (0-3); also starts both four-byte sequences again
//         read:  bits 3-0 which drives have an image, bit 7 start from C: first
//
// The images are those of the card module's slots 0-3 (sd_card's rstart / wstart),
// which gives this module the sector as a stream of 512 bytes, or takes it. The card
// module answers when it can: a fragmented file is translated by the companion, which
// may take long, so nothing here times out. A request is dropped only if its image is
// taken away or changed.
//
// reset is the power-on reset only: a reset of the PC in the middle of a transfer must
// not leave the card module with half a request.
//
// Copyright (C) 2026. GPL-3.0-or-later.
`timescale 1ns/1ps
module vdisk #(
    parameter int SETTLE = 400000      // clocks after a mount before a request (about 16 ms):
                                       // the start sector of a contiguous file arrives later
) (
    input  logic        clk,
    input  logic        reset,
    input  logic        machine_reset,   // the PC's own reset: the ports start again
    // CPU side
    input  logic [1:0]  a,
    input  logic        wr,              // one clock per byte
    input  logic        rd,
    input  logic [7:0]  wdata,
    output logic [7:0]  rdata,
    input  logic        boot_c_first,
    // card module (sd_card.v)
    input  logic [7:0]  image_mounted,
    input  logic [63:0] image_size,
    output logic [7:0]  sd_rstart,
    output logic [7:0]  sd_wstart,
    output logic [31:0] sd_rsector,
    input  logic        sd_rbusy,
    input  logic        sd_rdone,
    input  logic        sd_outen,
    input  logic [8:0]  sd_outaddr,
    input  logic [7:0]  sd_outbyte,
    output logic [7:0]  sd_inbyte,
    output logic        activity
);
    // ── the images ──
    logic [31:0] sectors [0:3];          // 0 = nothing mounted
    logic [3:0]  present;
    logic [3:0]  changed;                // one clock: mounted or ejected
    logic [3:0]  swapped;                // since the PC's reset: a hard disk must not change
    logic [19:0] settle_q;
    wire [31:0] new_sectors = |image_size[63:41] ? 32'hFFFFFFFF : image_size[40:9];
    always_ff @(posedge clk) begin
        changed <= 4'b0000;
        if (settle_q != 0) settle_q <= settle_q - 20'd1;
        if (machine_reset) swapped <= 4'b0000;
        else swapped <= swapped | changed;
        for (int i = 0; i < 4; i++)
            if (image_mounted[i]) begin
                sectors[i] <= new_sectors;
                present[i] <= new_sectors != 0;
                changed[i] <= 1'b1;
                settle_q   <= 20'(SETTLE);
            end
        if (reset) begin
            for (int i = 0; i < 4; i++) sectors[i] <= 32'd0;
            present <= 4'b0000;
            swapped <= 4'b0000;
            settle_q <= '0;
        end
    end

    typedef enum logic [2:0] { S_IDLE, S_SETTLE, S_REQ, S_XFER, S_DRAIN } state_t;
    state_t     state_q;

    // ── the sector buffer: card side and CPU side of one block RAM ──
    logic [8:0] ptr_q;
    logic [7:0] cpu_q;
    logic       reading_q;               // a card read is filling the buffer
    wire        cpu_we = wr && a == 2'd0 && state_q == S_IDLE;
    vdisk_ram buffer (
        .clk(clk),
        .we_a(sd_outen && reading_q), .addr_a(sd_outaddr), .din_a(sd_outbyte), .dout_a(sd_inbyte),
        .we_b(cpu_we), .addr_b(ptr_q), .din_b(wdata), .dout_b(cpu_q));

    // ── one transfer ──
    logic [1:0]  drive_q, xdrive_q;
    logic [31:0] lba_q;
    logic [1:0]  lba_n_q, size_n_q;
    logic        write_q, error_q;
    logic [19:0] drain_q;

    wire busy = state_q != S_IDLE;
    wire start_read  = wr && a == 2'd1 && wdata == 8'd1 && !busy;
    wire start_write = wr && a == 2'd1 && wdata == 8'd2 && !busy;
    wire possible    = present[drive_q] && lba_q < sectors[drive_q];

    assign activity = busy;
    assign sd_rsector = lba_q;
    always_comb begin
        sd_rstart = 8'h00;
        sd_wstart = 8'h00;
        if (state_q == S_REQ) begin
            if (write_q) sd_wstart[xdrive_q] = 1'b1;
            else         sd_rstart[xdrive_q] = 1'b1;
        end
    end

    always_ff @(posedge clk) begin
        // the CPU's accesses
        if ((wr || rd) && a == 2'd0 && !busy) ptr_q <= ptr_q + 9'd1;
        if (wr && a == 2'd1 && wdata == 8'd0 && !busy) ptr_q <= '0;
        if (wr && a == 2'd2 && !busy) begin
            case (lba_n_q)
                2'd0: lba_q[7:0]   <= wdata;
                2'd1: lba_q[15:8]  <= wdata;
                2'd2: lba_q[23:16] <= wdata;
                2'd3: lba_q[31:24] <= wdata;
            endcase
            lba_n_q <= lba_n_q + 2'd1;
        end
        if (rd && a == 2'd2) size_n_q <= size_n_q + 2'd1;
        if (wr && a == 2'd3 && !busy) begin drive_q <= wdata[1:0]; lba_n_q <= '0; size_n_q <= '0; end

        case (state_q)
            S_IDLE: if (start_read || start_write) begin
                        error_q <= !possible;
                        if (possible) begin
                            write_q <= start_write; xdrive_q <= drive_q; state_q <= S_SETTLE;
                        end
                    end
            // wait until the last mount is a while ago, and the card module is free
            S_SETTLE: if (changed[xdrive_q]) begin error_q <= 1'b1; ptr_q <= '0; state_q <= S_IDLE; end
                      else if (settle_q == 0 && !sd_rbusy) begin
                          reading_q <= !write_q; state_q <= S_REQ;
                      end
            // the request is held until the card module has taken it
            S_REQ: if (sd_rbusy) state_q <= S_XFER;
                   else if (changed[xdrive_q]) begin
                       error_q <= 1'b1; reading_q <= 1'b0; drain_q <= '1; state_q <= S_DRAIN;
                   end
            S_XFER: if (sd_rdone) begin
                        reading_q <= 1'b0; ptr_q <= '0; state_q <= S_IDLE;
                    end
            // given up: but the card module may have taken the request just before.
            // Let such a transfer run out (about 40 ms with nothing happening ends it).
            default: if (sd_rbusy) begin reading_q <= 1'b0; write_q <= 1'b0; state_q <= S_XFER; end
                     else if (drain_q == 0) begin ptr_q <= '0; state_q <= S_IDLE; end
                     else drain_q <= drain_q - 20'd1;
        endcase

        if (machine_reset) begin drive_q <= '0; lba_n_q <= '0; size_n_q <= '0; end
        if (reset) begin
            state_q <= S_IDLE; reading_q <= 1'b0; error_q <= 1'b0; ptr_q <= '0;
            drive_q <= '0; lba_n_q <= '0; size_n_q <= '0; lba_q <= '0; write_q <= 1'b0; xdrive_q <= '0;
        end
    end

    wire [31:0] cur_size = sectors[drive_q];
    always_comb begin
        case (a)
            2'd0: rdata = cpu_q;
            2'd1: rdata = {busy, present[drive_q], swapped[drive_q], 4'b0000, error_q};
            2'd2: rdata = cur_size[{size_n_q, 3'b000} +: 8];
            default: rdata = {boot_c_first, 3'b000, present};
        endcase
    end
endmodule

// 512 bytes with two ports (Gowin: one block RAM).
module vdisk_ram (
    input  logic       clk,
    input  logic       we_a,
    input  logic [8:0] addr_a,
    input  logic [7:0] din_a,
    output logic [7:0] dout_a,
    input  logic       we_b,
    input  logic [8:0] addr_b,
    input  logic [7:0] din_b,
    output logic [7:0] dout_b
);
    logic [7:0] ram [0:511];
    always @(posedge clk)
        if (we_a) begin ram[addr_a] <= din_a; dout_a <= din_a; end
        else dout_a <= ram[addr_a];
    always @(posedge clk)
        if (we_b) begin ram[addr_b] <= din_b; dout_b <= din_b; end
        else dout_b <= ram[addr_b];
endmodule
