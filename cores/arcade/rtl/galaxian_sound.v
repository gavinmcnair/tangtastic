// Galaxian's discrete sound: the pitch counter, the three "formation"
// oscillators with their slow sweep, and the sampled fire and hit effects.
//
// A Verilog translation, onto one clock with an enable at the pixel rate, of
// mc_sound_a.vhd, mc_sound_b.vhd, mc_sound_vco.vhd and the sound latches of
// galaxian.vhd (FPGA Galaxian, Copyright (c) 2004 Katsumi Degawa, "freeware
// for non-commercial use"; vendor/galaxian). The gated clocks of the original
// became enables. The fire and hit samples and the sine table are the
// original's (gen/*.hex, made by tools/make_tables.py).
module galaxian_sound #(
    parameter FIRE_FILE = "fir.hex",
    parameter HIT_FILE  = "hit.hex",
    parameter SINE_FILE = "sine.hex"
) (
    input  wire        clk,
    input  wire        ce_6,          // pixel enable (6 MHz)
    input  wire        reset,

    // CPU writes (levels, data stable while high)
    input  wire        wr_6000,
    input  wire        wr_6800,
    input  wire        wr_7800,
    input  wire [2:0]  addr,
    input  wire [7:0]  data,

    output reg  [10:0] audio          // unsigned
);
    // ---- the latches (parts 9L and 9M) ----
    reg [2:0] fs;
    reg       hit, fire, vol1, vol2;
    reg [3:0] dac;
    reg [7:0] pitch;
    always @(posedge clk) begin
        if (reset) begin
            fs <= 3'd0; hit <= 1'b0; fire <= 1'b0; vol1 <= 1'b0; vol2 <= 1'b0;
            dac <= 4'hf;              // pulled up on the board
            pitch <= 8'd0;
        end else begin
            if (wr_6800)
                case (addr)
                    3'd0: fs[0] <= data[0];
                    3'd1: fs[1] <= data[0];
                    3'd2: fs[2] <= data[0];
                    3'd3: hit <= data[0];
                    3'd5: fire <= data[0];
                    3'd6: vol1 <= data[0];
                    3'd7: vol2 <= data[0];
                    default: ;
                endcase
            if (wr_6000 && addr[2]) dac[addr[1:0]] <= data[0];
            if (wr_7800) pitch <= data;
        end
    end

    // ---- A: the pitch counter at 1.5 MHz and the 4 bit counter it drives ----
    reg [1:0] div4;
    reg [7:0] count;
    reg [3:0] steps;
    reg       was_full;
    wire      full = count == 8'hff;
    always @(posedge clk) begin
        if (ce_6) begin
            div4 <= div4 + 2'd1;
            if (div4 == 2'd3) count <= full ? pitch : count + 8'd1;
        end
        was_full <= full;
        if (full && !was_full) steps <= steps + 4'd1;
        if (reset) begin
            div4 <= 2'd0; count <= 8'd0; steps <= 4'd0; was_full <= 1'b0;
        end
    end

    reg [7:0] sdat_a;
    always @(posedge clk)
        if (ce_6)
            sdat_a <= 8'h14 + (steps[0] ? 8'h2a : 8'h00)
                            + (steps[2] ? (vol1 ? 8'h69 : 8'h39) : 8'h00)
                            + (steps[3] && vol2 ? 8'h48 : 8'h00);

    // ---- B: fire and hit samples at 11 kHz ----
    localparam [9:0]  SAMPLE_TIME = 10'd544;
    localparam [15:0] FIRE_CNT = 16'h1646, HIT_CNT = 16'h2000;
    reg [9:0] sample;
    reg       sample_pls;
    always @(posedge clk)
        if (reset) begin
            sample <= 10'd0; sample_pls <= 1'b0;
        end else if (ce_6) begin
            if (sample == SAMPLE_TIME - 10'd1) begin
                sample <= 10'd0; sample_pls <= 1'b1;
            end else begin
                sample <= sample + 10'd1; sample_pls <= 1'b0;
            end
        end

    // the hardware gates both effects with "any oscillator on" nowhere: fire
    // and hit are their latches alone
    reg [1:0]  fire_ff, hit_ff;
    reg        fire_trg, hit_trg;
    reg [15:0] fire_addr, hit_addr;
    always @(posedge clk)
        if (reset) begin
            fire_ff <= 2'd0; hit_ff <= 2'd0; fire_trg <= 1'b0; hit_trg <= 1'b0;
            fire_addr <= FIRE_CNT; hit_addr <= HIT_CNT;
        end else if (ce_6) begin
            fire_ff <= {fire_ff[0], fire};
            fire_trg <= !fire_ff[1] && fire_ff[0];
            hit_ff <= {hit_ff[0], hit};
            hit_trg <= !hit_ff[1] && hit_ff[0];
            if (fire_trg) fire_addr <= 16'd0;
            else if (sample_pls && fire_addr <= FIRE_CNT) fire_addr <= fire_addr + 16'd1;
            if (hit_trg) hit_addr <= 16'd0;
            else if (sample_pls && hit_addr <= HIT_CNT) hit_addr <= hit_addr + 16'd1;
        end

    reg [7:0] fire_rom [0:8191];
    reg [7:0] hit_rom [0:8191];
    initial $readmemh(FIRE_FILE, fire_rom);
    initial $readmemh(HIT_FILE, hit_rom);
    reg [7:0] wav_fire, wav_hit;
    always @(posedge clk) if (ce_6) wav_fire <= fire_rom[fire_addr[12:0]];
    always @(posedge clk) if (ce_6) wav_hit <= hit_rom[hit_addr[12:0]];

    // ---- B: the slow sweep and the three oscillators ----
    reg [24:0] sweep;
    always @(posedge clk)
        if (reset) sweep <= 25'd0;
        else if (ce_6) sweep <= sweep + {20'd0, {1'b0, ~dac} + 5'd4};

    reg [7:0] step1, step2, step3;
    always @(posedge clk)
        if (ce_6)
            case (sweep[23:19])
                5'd0:  begin step1 <= 8'h2e; step2 <= 8'h3e; step3 <= 8'h5d; end
                5'd1:  begin step1 <= 8'h2e; step2 <= 8'h3d; step3 <= 8'h5c; end
                5'd2:  begin step1 <= 8'h2d; step2 <= 8'h3c; step3 <= 8'h5a; end
                5'd3:  begin step1 <= 8'h2d; step2 <= 8'h3b; step3 <= 8'h59; end
                5'd4:  begin step1 <= 8'h2c; step2 <= 8'h3a; step3 <= 8'h58; end
                5'd5:  begin step1 <= 8'h2b; step2 <= 8'h3a; step3 <= 8'h57; end
                5'd6:  begin step1 <= 8'h2b; step2 <= 8'h39; step3 <= 8'h55; end
                5'd7:  begin step1 <= 8'h2a; step2 <= 8'h38; step3 <= 8'h54; end
                5'd8:  begin step1 <= 8'h29; step2 <= 8'h37; step3 <= 8'h53; end
                5'd9:  begin step1 <= 8'h29; step2 <= 8'h36; step3 <= 8'h52; end
                5'd10: begin step1 <= 8'h28; step2 <= 8'h35; step3 <= 8'h50; end
                5'd11: begin step1 <= 8'h28; step2 <= 8'h35; step3 <= 8'h4f; end
                5'd12: begin step1 <= 8'h27; step2 <= 8'h34; step3 <= 8'h4e; end
                5'd13: begin step1 <= 8'h26; step2 <= 8'h33; step3 <= 8'h4c; end
                5'd14: begin step1 <= 8'h26; step2 <= 8'h32; step3 <= 8'h4b; end
                5'd15: begin step1 <= 8'h25; step2 <= 8'h31; step3 <= 8'h4a; end
                5'd16: begin step1 <= 8'h24; step2 <= 8'h30; step3 <= 8'h49; end
                5'd17: begin step1 <= 8'h24; step2 <= 8'h30; step3 <= 8'h47; end
                5'd18: begin step1 <= 8'h23; step2 <= 8'h2f; step3 <= 8'h46; end
                5'd19: begin step1 <= 8'h22; step2 <= 8'h2e; step3 <= 8'h45; end
                5'd20: begin step1 <= 8'h22; step2 <= 8'h2d; step3 <= 8'h44; end
                5'd21: begin step1 <= 8'h21; step2 <= 8'h2c; step3 <= 8'h42; end
                5'd22: begin step1 <= 8'h21; step2 <= 8'h2b; step3 <= 8'h41; end
                5'd23: begin step1 <= 8'h20; step2 <= 8'h2b; step3 <= 8'h40; end
                5'd24: begin step1 <= 8'h1f; step2 <= 8'h2a; step3 <= 8'h3f; end
                5'd25: begin step1 <= 8'h1f; step2 <= 8'h29; step3 <= 8'h3d; end
                5'd26: begin step1 <= 8'h1e; step2 <= 8'h28; step3 <= 8'h3c; end
                5'd27: begin step1 <= 8'h1d; step2 <= 8'h27; step3 <= 8'h3b; end
                5'd28: begin step1 <= 8'h1d; step2 <= 8'h26; step3 <= 8'h3a; end
                5'd29: begin step1 <= 8'h1c; step2 <= 8'h26; step3 <= 8'h38; end
                5'd30: begin step1 <= 8'h1c; step2 <= 8'h25; step3 <= 8'h37; end
                default: begin step1 <= 8'h1b; step2 <= 8'h24; step3 <= 8'h36; end
            endcase

    // One sine table, read for the three oscillators in turn: 6 MHz is a
    // quarter of clk, so each gets a read between two enables.
    reg [15:0] sine_rom [0:127];     // values up to 16383
    initial $readmemh(SINE_FILE, sine_rom);

    reg [19:0] ctr1, ctr2, ctr3;
    reg [1:0]  slot;
    wire [19:0] ctr = slot == 2'd0 ? ctr1 : slot == 2'd1 ? ctr2 : ctr3;
    wire [6:0]  index = ctr[18] ? ~ctr[17:11] : ctr[17:11];
    wire [15:0] sine_word = sine_rom[index];
    wire [13:0] quarter = sine_word[13:0];
    wire [14:0] wave = ctr[19] ? 15'h4000 - {1'b0, quarter}
                               : 15'h4000 + {1'b0, quarter};
    reg [7:0] wav1, wav2, wav3;
    always @(posedge clk) begin
        if (ce_6) slot <= 2'd0;
        else if (slot != 2'd3) slot <= slot + 2'd1;
        // an oscillator that is off keeps its last value, as in the original
        if (slot == 2'd0 && fs[0]) wav1 <= wave[14:7];
        if (slot == 2'd1 && fs[1]) wav2 <= wave[14:7];
        if (slot == 2'd2 && fs[2]) wav3 <= wave[14:7];
        if (ce_6) begin
            if (fs[0]) ctr1 <= ctr1 + {12'd0, step1};
            if (fs[1]) ctr2 <= ctr2 + {12'd0, step2};
            if (fs[2]) ctr3 <= ctr3 + {12'd0, step3};
        end
        if (reset) begin
            ctr1 <= 20'd0; ctr2 <= 20'd0; ctr3 <= 20'd0;
            wav1 <= 8'd0; wav2 <= 8'd0; wav3 <= 8'd0;
            slot <= 2'd3;
        end
    end

    reg [10:0] sum;
    always @(posedge clk)
        if (ce_6)
            sum <= {6'd0, wav3[7:3]} + {6'd0, wav2[7:3]} + {6'd0, wav1[7:3]}
                 + {3'd0, wav_fire} + {3'd0, wav_hit};
    wire [7:0] sdat_b = sum[10] ? 8'hff : sum[9:2];

    // as Arcade-Galaxian.sv mixes them
    always @(posedge clk)
        audio <= {1'b0, sdat_b, 2'b00} + {3'd0, sdat_a};
endmodule
