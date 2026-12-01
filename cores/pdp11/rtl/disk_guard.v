// disk_guard.v: keeps the disk controllers inside their image files.
//
// sd_card.v adds the file's first card sector to the sector a controller asks
// for and checks nothing. A controller that goes past the end of a short image
// (V6 Unix swapping on a truncated RK05 pack, a wrong RM/RP type) would write
// over whatever follows the file on the card. Requests at or past the end are
// answered here and never reach the card: a read gives zeros, a write fails.
//
// Sits between the four controller ports and sd_card.v, in sd_card.v's clock.
// SPDX-License-Identifier: 0BSD

module disk_guard (
    input             clk,
    input             rstn,

    // from sd_card.v: image inserted or removed (size 0)
    input      [7:0]  image_mounted,
    input      [31:0] image_size,

    // controller side, slot i in bit i / bits 32*i+31 : 32*i
    input      [3:0]  req_read,
    input      [3:0]  req_write,
    input      [127:0] req_sector,
    output     [3:0]  rsp_grant,
    output     [3:0]  rsp_done,
    output     [3:0]  rsp_wr_err,
    output     [3:0]  rsp_outen,
    output     [35:0] rsp_outaddr,
    output     [31:0] rsp_outbyte,

    // sd_card.v side
    output     [7:0]  card_rstart,
    output     [7:0]  card_wstart,
    output     [31:0] card_sector,
    input             card_busy,
    input      [2:0]  card_src,
    input             card_done,
    input             card_wr_err,
    input             card_outen,
    input      [8:0]  card_outaddr,
    input      [7:0]  card_outbyte
);

    // whole sectors in each slot's image; 0 = nothing mounted
    reg [22:0] blocks0 = 0, blocks1 = 0, blocks2 = 0, blocks3 = 0;

    always @(posedge clk) begin
        if (!rstn) begin
            blocks0 <= 0; blocks1 <= 0; blocks2 <= 0; blocks3 <= 0;
        end else begin
            if (image_mounted[0]) blocks0 <= image_size[31:9];
            if (image_mounted[1]) blocks1 <= image_size[31:9];
            if (image_mounted[2]) blocks2 <= image_size[31:9];
            if (image_mounted[3]) blocks3 <= image_size[31:9];
        end
    end

    wire [3:0] outside;
    assign outside[0] = req_sector[31:0]   >= {9'd0, blocks0};
    assign outside[1] = req_sector[63:32]  >= {9'd0, blocks1};
    assign outside[2] = req_sector[95:64]  >= {9'd0, blocks2};
    assign outside[3] = req_sector[127:96] >= {9'd0, blocks3};

    wire [3:0] pass_read  = req_read  & ~outside;
    wire [3:0] pass_write = req_write & ~outside;
    wire [3:0] passing    = pass_read | pass_write;
    assign card_rstart = {4'd0, pass_read};
    assign card_wstart = {4'd0, pass_write};
    // the lowest requesting slot, as sd_card.v picks it
    assign card_sector = passing[0] ? req_sector[31:0]  :
                         passing[1] ? req_sector[63:32] :
                         passing[2] ? req_sector[95:64] :
                         passing[3] ? req_sector[127:96] : 32'd0;

    // answer for a request outside the image
    wire [3:0] refused = (req_read | req_write) & outside;
    localparam IDLE = 2'd0, RUN = 2'd1, FINISH = 2'd2, RELEASE = 2'd3;
    reg [1:0] state = IDLE;
    reg [1:0] slot = 0;
    reg       writing = 0;
    reg [8:0] count = 0;

    always @(posedge clk) begin
        if (!rstn) begin
            state <= IDLE;
            count <= 0;
        end else case (state)
            IDLE: if (refused != 0) begin
                slot <= refused[0] ? 2'd0 : refused[1] ? 2'd1 :
                        refused[2] ? 2'd2 : 2'd3;
                writing <= refused[0] ? req_write[0] : refused[1] ? req_write[1] :
                           refused[2] ? req_write[2] : req_write[3];
                count <= 0;
                state <= RUN;
            end
            // 512 clocks: long enough for the controller's clock to see grant
            RUN: begin
                count <= count + 9'd1;
                if (count == 9'd511) state <= FINISH;
            end
            FINISH: state <= RELEASE;
            RELEASE: if (!req_read[slot] && !req_write[slot]) state <= IDLE;
        endcase
    end

    genvar i;
    generate
        for (i = 0; i < 4; i = i + 1) begin : slots
            wire mine = state != IDLE && state != RELEASE && slot == i;
            wire card = card_src == i;
            assign rsp_grant[i]  = mine | (card_busy & card);
            assign rsp_done[i]   = mine ? state == FINISH : card_done & card;
            assign rsp_wr_err[i] = mine ? writing : card_wr_err & card;
            assign rsp_outen[i]  = mine ? state == RUN && !writing : card_outen & card;
            assign rsp_outaddr[9*i+8:9*i] = mine ? count : card_outaddr;
            assign rsp_outbyte[8*i+7:8*i] = mine ? 8'd0 : card_outbyte;
        end
    endgenerate
endmodule
