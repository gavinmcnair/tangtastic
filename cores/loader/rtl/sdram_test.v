// A memory test for the SDRAM through sdram_slow.v, for a test build of the
// menu core (soc.v, MEMORY_TEST): the whole memory is written, left for a
// while (the refresh has to keep it) and read back, again and again, with a
// different pattern each time. Every word's pattern holds its own address.
module sdram_test #(
    parameter integer ADDR_BITS    = 21,        // words tested: 2^ADDR_BITS
    parameter integer PAUSE_CLOCKS = 74250000   // between writing and reading
) (
    input  wire        clk,
    input  wire        reset,

    output reg         req,
    output reg         we,
    output wire [20:0] addr,
    output wire [31:0] wdata,
    input  wire        ack,
    input  wire [31:0] rdata,
    input  wire        rvalid,
    input  wire        ready,

    output reg         running,     // the memory answered and the test goes on
    output reg         passed,      // at least one whole pass was right
    output reg         beat,        // changes with every pass finished
    output reg         failed       // a word was wrong (stays on)
);
    localparam [1:0] S_START = 2'd0, S_WRITE = 2'd1, S_PAUSE = 2'd2, S_READ = 2'd3;
    reg [1:0]  state;
    reg [1:0]  pattern;
    reg [20:0] at;
    reg [26:0] wait_count;
    reg        waiting;             // a read is on its way

    assign addr = at;
    assign wdata = {at[10:0], at} ^ {32{pattern[0]}} ^
                   (pattern[1] ? 32'ha5a5a5a5 : 32'd0);
    wire last = &at[ADDR_BITS-1:0];

    always @(posedge clk) begin
        if (reset) begin
            state <= S_START; pattern <= 2'd0; at <= 21'd0; wait_count <= 27'd0;
            req <= 1'b0; we <= 1'b0; waiting <= 1'b0;
            running <= 1'b0; passed <= 1'b0; beat <= 1'b0; failed <= 1'b0;
        end else case (state)
            S_START: if (ready) begin
                running <= 1'b1;
                state <= S_WRITE;
                at <= 21'd0;
                req <= 1'b1;
                we <= 1'b1;
            end
            S_WRITE: if (ack) begin
                if (last) begin
                    req <= 1'b0;
                    wait_count <= 27'd0;
                    state <= S_PAUSE;
                end else
                    at <= at + 21'd1;
            end
            S_PAUSE: if (wait_count == PAUSE_CLOCKS - 1) begin
                at <= 21'd0;
                req <= 1'b1;
                we <= 1'b0;
                state <= S_READ;
            end else
                wait_count <= wait_count + 27'd1;
            S_READ: begin
                if (ack) begin
                    req <= 1'b0;
                    waiting <= 1'b1;
                end
                if (waiting && rvalid) begin
                    waiting <= 1'b0;
                    if (rdata != wdata) failed <= 1'b1;
                    if (last) begin
                        pattern <= pattern + 2'd1;
                        beat <= !beat;
                        if (!failed && rdata == wdata) passed <= 1'b1;
                        at <= 21'd0;
                        we <= 1'b1;
                        state <= S_WRITE;
                    end else
                        at <= at + 21'd1;
                    req <= 1'b1;
                end
            end
        endcase
    end
endmodule
