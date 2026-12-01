// Takes a game file from the system (a drive mount in slot 0), checks its
// header and streams the ROM image into JTFRAME's download port. Replaces
// upstream's flash_loader.v; the file is upstream's flash slot format:
//   0-3   "JTKN"
//   4-7   length of the ROM image in bytes, big endian
//   8-9   DIP switches, little endian (JTFRAME dipsw[15:0])
//   10    sound volume (JTFRAME snd_vol)
//   11    flags (new here, 0 in upstream's images): bit 0 = coins go to the
//         second coin slot (Chelnov), bit 1 = difficulty is DIP bits 11:10
//         (Chelnov, Wonder Planet; Karnov has it in 13:12)
//   12-15 zero
//   16-   the ROM image
// SPDX-License-Identifier: GPL-3.0-only
module nd_loader #(
    parameter integer SETTLE_BITS = 16
) (
    input  wire        clk,
    input  wire        reset,          // power on only

    input  wire        mem_ready,      // the SDRAM is initialised

    // sd_card.v, slot 0
    input  wire        mounted,
    input  wire [63:0] image_size,
    output wire        sd_rstart,
    output wire [31:0] sd_rsector,
    input  wire        sd_rbusy,
    input  wire        sd_rdone,
    input  wire        sd_outen,
    input  wire [8:0]  sd_outaddr,
    input  wire [7:0]  sd_outbyte,

    // JTFRAME download port
    output reg  [20:0] ioctl_addr,
    output reg  [7:0]  ioctl_dout,
    output reg         ioctl_wr,
    output reg         ioctl_rom,      // high while the image is streamed
    input  wire        dwnld_busy,

    output reg         loading,        // a file is on its way
    output reg         ready,          // a good game is in memory
    output reg         bad,            // the last file was not a game
    output reg  [15:0] dipsw,
    output reg  [7:0]  snd_vol,
    output reg  [1:0]  flags,
    output reg  [5:0]  progress        // 0..32
);
    localparam [31:0] MAXLEN = 32'h200000;     // 2 MB, more than any set

    wire       l_loading, l_loaded, l_start, l_rejected, l_valid;
    wire [31:0] l_size;
    wire [7:0] l_data;
    wire       take;

    companion_rom_loader #(
        .MAX_BYTES(MAXLEN + 32'd16), .SETTLE_BITS(SETTLE_BITS)
    ) u_file (
        .clk(clk), .reset(reset),
        .mounted(mounted), .image_size(image_size),
        .sd_rstart(sd_rstart), .sd_rsector(sd_rsector),
        .sd_rbusy(sd_rbusy), .sd_rdone(sd_rdone),
        .sd_outen(sd_outen), .sd_outaddr(sd_outaddr), .sd_outbyte(sd_outbyte),
        .sd_active(),
        .loading(l_loading), .loaded(l_loaded), .start(l_start), .size(l_size),
        .rejected(l_rejected),
        .data(l_data), .valid(l_valid), .ready(take)
    );

    // One byte every 32 clocks at the most, as upstream's flash loader did:
    // jtframe_dwnld holds only one write while another is on its way.
    reg [4:0] pace;
    assign take = mem_ready && pace == 5'd31;

    reg [4:0]  hcnt;        // header bytes seen, 16 = in the image
    reg        hbad;
    reg [31:0] len;
    reg [21:0] left;
    reg [15:0] step;        // len / 40, for the bar
    reg [21:0] bar_cnt;
    reg        got_all;
    reg [11:0] tail;
    reg        busy;        // between start and the verdict

    wire fire = l_valid && take;

    // The length must be what the file really holds. Worked out in two steps
    // every clock (a 32 bit subtraction and comparisons are too long for one):
    // len is complete 8 bytes, at least 256 clocks, before it is looked at.
    reg [31:0] room;
    reg        len_bad;
    always @(posedge clk) begin
        room <= l_size - 32'd16;
        len_bad <= len == 32'd0 || len > MAXLEN || len > room;
    end

    always @(posedge clk) begin
        ioctl_wr <= 1'b0;
        pace <= fire ? 5'd0 : pace + {4'd0, pace != 5'd31};

        if (fire) begin
            if (!hcnt[4]) begin
                hcnt <= hcnt + 5'd1;
                case (hcnt[3:0])
                    4'd0:  if (l_data != "J") hbad <= 1'b1;
                    4'd1:  if (l_data != "T") hbad <= 1'b1;
                    4'd2:  if (l_data != "K") hbad <= 1'b1;
                    4'd3:  if (l_data != "N") hbad <= 1'b1;
                    4'd4, 4'd5, 4'd6, 4'd7: len <= {len[23:0], l_data};
                    4'd8:  dipsw[7:0] <= l_data;
                    4'd9:  dipsw[15:8] <= l_data;
                    4'd10: snd_vol <= l_data;
                    4'd11: flags <= l_data[1:0];
                    4'd15: begin
                        if (len_bad)
                            hbad <= 1'b1;
                        left <= len[21:0];
                        step <= {len[20:5]};        // len / 32: 32 blocks
                    end
                    default: ;
                endcase
            end else if (!hbad && left != 22'd0) begin
                ioctl_rom <= 1'b1;
                ioctl_dout <= l_data;
                ioctl_addr <= ioctl_rom ? ioctl_addr + 21'd1 : 21'd0;
                ioctl_wr <= 1'b1;
                left <= left - 22'd1;
                if (left == 22'd1) got_all <= 1'b1;
                if (bar_cnt + 22'd1 >= {6'd0, step}) begin
                    bar_cnt <= 22'd0;
                    if (progress != 6'd32) progress <= progress + 6'd1;
                end else
                    bar_cnt <= bar_cnt + 22'd1;
            end
        end

        // The file has been delivered: end the download, let the last writes
        // reach the SDRAM, then say whether there is a game.
        if (busy && !l_loading && !l_start && l_loaded) begin
            ioctl_rom <= 1'b0;
            if (ioctl_rom || dwnld_busy) tail <= 12'd0;
            else if (!(&tail)) tail <= tail + 12'd1;
            else begin
                busy <= 1'b0;
                loading <= 1'b0;
                ready <= got_all && !hbad;
                bad <= !(got_all && !hbad);
            end
        end

        if (l_rejected && !busy && !ready) bad <= 1'b1;

        // A new file, at any time: start over. The old game is gone.
        if (l_start) begin
            busy <= 1'b1;
            loading <= 1'b1;
            ready <= 1'b0;
            bad <= 1'b0;
            ioctl_rom <= 1'b0;
            ioctl_wr <= 1'b0;
            hcnt <= 5'd0;
            hbad <= 1'b0;
            got_all <= 1'b0;
            progress <= 6'd0;
            bar_cnt <= 22'd0;
            tail <= 12'd0;
        end
        if (reset) begin
            busy <= 1'b0;
            loading <= 1'b0;
            ready <= 1'b0;
            bad <= 1'b0;
            ioctl_rom <= 1'b0;
            ioctl_wr <= 1'b0;
            ioctl_addr <= 21'd0;
            ioctl_dout <= 8'd0;
            dipsw <= 16'hffff;
            snd_vol <= 8'h80;
            flags <= 2'd0;
            progress <= 6'd0;
            hcnt <= 5'd0;
            pace <= 5'd0;
        end
    end
endmodule
