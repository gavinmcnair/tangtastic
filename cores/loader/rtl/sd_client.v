// The core's own access to the menu disk (drive 0) through MiSTle's sd_card:
// one 512 byte sector at a time, into or out of a buffer the processor reads.
// The Pico mounts the image; the sector numbers are positions in that file.
module sd_client (
    input  wire        clk,
    input  wire        reset,

    // processor side
    input  wire        start_read,   // pulses
    input  wire        start_write,
    input  wire        abort,
    input  wire [31:0] sector,
    output wire        busy,
    output reg         mounted,      // drive 0 holds an image
    output reg  [7:0]  mounts,       // counts every insert and removal

    input  wire        buf_ce,
    input  wire        buf_we,
    input  wire [8:0]  buf_addr,
    input  wire [7:0]  buf_din,
    output wire [7:0]  buf_dout,

    // sd_card side
    output wire [7:0]  rstart,
    output wire [7:0]  wstart,
    output wire [31:0] rsector,
    input  wire        rbusy,
    input  wire        rdone,
    input  wire        outen,
    input  wire [8:0]  outaddr,
    input  wire [7:0]  outbyte,
    output wire [7:0]  inbyte,
    input  wire [7:0]  image_mounted,
    input  wire [63:0] image_size
);
    localparam IDLE = 2'd0, REQUEST = 2'd1, TRANSFER = 2'd2;
    reg [1:0] state;
    reg       writing;

    assign busy = state != IDLE;
    // the request is held until the card starts on it
    assign rstart = {7'd0, state == REQUEST && !writing};
    assign wstart = {7'd0, state == REQUEST && writing};
    assign rsector = sector;

    always @(posedge clk) begin
        if (reset || abort) begin
            state <= IDLE;
            writing <= 1'b0;
        end else case (state)
            IDLE:
                if (start_read || start_write) begin
                    writing <= start_write;
                    state <= REQUEST;
                end
            REQUEST:
                if (rbusy) state <= TRANSFER;
            default:
                if (rdone) state <= IDLE;
        endcase
    end

    always @(posedge clk)
        if (reset) begin
            mounted <= 1'b0;
            mounts <= 8'd0;
        end else if (image_mounted[0]) begin
            mounted <= image_size != 64'd0;
            mounts <= mounts + 8'd1;
        end

    sector_dpram buffer (
        // card side
        .clka(clk), .reseta(1'b0), .cea(1'b1), .ocea(1'b1),
        .ada(outaddr), .wrea(outen && !writing), .dina(outbyte), .douta(inbyte),
        // processor side
        .clkb(clk), .resetb(1'b0), .ceb(buf_ce), .oceb(1'b1),
        .adb(buf_addr), .wreb(buf_we), .dinb(buf_din), .doutb(buf_dout)
    );
endmodule
