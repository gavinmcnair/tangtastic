// Clock enables of the console, made from the 64.8 MHz system clock. Written
// for this project, with the enable phases of the Nano 20K SMSTang fork's
// sms_nano_ce.sv (itself those of SMS_MiSTer).
//
// One "phase" is a cycle of the console's 53.69 MHz master clock; 30 of them
// make the pattern below. The phase rate is the exact fraction N/D of the
// system clock chosen so that one console frame (342 x 262 pixels of 10
// phases, 896040 phases) takes exactly as long as one HDMI frame of
// 1661 x 746 pixels at 74.25 MHz. Both clocks come from the one 27 MHz
// crystal (64.8 = 27 * 12 / 5, 74.25 = 27 * 11 / 4), so the two never drift:
//   N/D = 896040 / (1661 * 746 * 64.8 / 74.25) = 186675 / 225292
// which is 53.6927 MHz, 8.5 parts per million below a real console.
module sms_ce #(
    parameter [17:0] N = 18'd186675,
    parameter [17:0] D = 18'd225292
) (
    input  wire clk,
    input  wire restart,      // pulse: start the pattern again from phase 0
    output reg  ce_cpu,       // every 15th phase: 3.58 MHz
    output reg  ce_vdp,       // every 5th: 10.7 MHz
    output reg  ce_pix,       // every 10th: 5.37 MHz
    output reg  ce_sp         // every 2nd (odd phases)
);
    reg [17:0] acc = 18'd0;
    reg [4:0]  phase = 5'd0;
    wire [18:0] sum = {1'b0, acc} + {1'b0, N};
    wire        step = sum >= {1'b0, D};
    wire [18:0] rest = sum - {1'b0, D};

    always @(posedge clk) begin
        ce_cpu <= 1'b0;
        ce_vdp <= 1'b0;
        ce_pix <= 1'b0;
        ce_sp <= 1'b0;
        if (restart) begin
            acc <= 18'd0;
            phase <= 5'd0;
        end else if (step) begin
            acc <= rest[17:0];
            phase <= (phase == 5'd29) ? 5'd0 : phase + 5'd1;
            ce_sp <= phase[0];
            ce_vdp <= phase == 5'd4 || phase == 5'd9 || phase == 5'd14 ||
                      phase == 5'd19 || phase == 5'd24 || phase == 5'd29;
            ce_pix <= phase == 5'd9 || phase == 5'd19 || phase == 5'd29;
            ce_cpu <= phase == 5'd9 || phase == 5'd24;
        end else
            acc <= sum[17:0];
    end
endmodule
