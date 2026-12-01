// Stands in for the MiSTer core's "extra sprites" option (more than ten sprites
// per line, not a Game Boy feature), which this core never enables. It replaces
// vendor/opgbc/rtl/gb/sprites_extra.v and sprites_extra_store.v, whose six
// stores drive shared tri-state buses inside the chip (Gowin 1.9.11.03 warns
// about them and synthesis of the picture unit did not finish with them here).
//
// With extra_spr_en low, as gb_soc ties it, the original never evaluates a
// sprite: oam_eval_extra, tile_fetch and spr_found stay low. video.v reads the
// other outputs only while spr_found is high, so their values do not matter.
module sprites_extra (
    input         clk,
    input         ce,
    input         extra_spr_en,
    input         oam_eval_end,
    input         oam_eval_clk,
    input         oam_eval_reset,
    input         size16,
    input  [5:0]  oam_index,
    input  [3:0]  sprite_cnt,
    input  [7:0]  oam_l_q,
    input  [7:0]  oam_h_q,
    input  [7:0]  v_cnt,
    input  [7:0]  h_cnt,
    input         extra_wait,
    output        oam_eval_extra,
    output [7:1]  oam_extra_addr,
    output [7:0]  spr_fetch_attr,
    output        tile_fetch,
    output [11:0] tile_addr,
    input  [7:0]  tile_data_in,
    output        spr_found,
    output [7:0]  spr_tile0,
    output [7:0]  spr_tile1,
    output [2:0]  spr_cgb_pal,
    output [3:0]  spr_index,
    output        spr_pal,
    output        spr_prio
);
    assign oam_eval_extra = 1'b0;
    assign oam_extra_addr = 7'd0;
    assign spr_fetch_attr = 8'd0;
    assign tile_fetch = 1'b0;
    assign tile_addr = 12'd0;
    assign spr_found = 1'b0;
    assign spr_tile0 = 8'd0;
    assign spr_tile1 = 8'd0;
    assign spr_cgb_pal = 3'd0;
    assign spr_index = 4'd0;
    assign spr_pal = 1'b0;
    assign spr_prio = 1'b0;
endmodule
