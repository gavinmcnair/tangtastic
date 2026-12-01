// 1280x720 at 60 Hz (CEA-861 mode 4): 74.25 MHz pixel clock, 1650 x 750 total,
// both syncs active high. x/y count the visible area first.
module video_timing (
    input  wire        clk,
    input  wire        reset,
    output reg  [10:0] x,       // 0..1649, visible when < 1280
    output reg  [9:0]  y,       // 0..749, visible when < 720
    output wire        de,
    output wire        hsync,
    output wire        vsync
);
    localparam H_VISIBLE = 1280, H_FRONT = 110, H_SYNC = 40, H_TOTAL = 1650;
    localparam V_VISIBLE = 720,  V_FRONT = 5,   V_SYNC = 5,  V_TOTAL = 750;

    always @(posedge clk) begin
        if (reset) begin
            x <= 11'd0;
            y <= 10'd0;
        end else if (x == H_TOTAL - 1) begin
            x <= 11'd0;
            y <= (y == V_TOTAL - 1) ? 10'd0 : y + 10'd1;
        end else
            x <= x + 11'd1;
    end

    assign de    = (x < H_VISIBLE) && (y < V_VISIBLE);
    assign hsync = (x >= H_VISIBLE + H_FRONT) && (x < H_VISIBLE + H_FRONT + H_SYNC);
    assign vsync = (y >= V_VISIBLE + V_FRONT) && (y < V_VISIBLE + V_FRONT + V_SYNC);
endmodule
