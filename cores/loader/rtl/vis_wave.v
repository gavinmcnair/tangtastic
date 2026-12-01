// A wave for the visualisations: phase 0..1023 a whole turn, three clocks later,
// "fine" -511..511 and "value" a quarter of that, -128..127.  sim/wave_table.h
// has the same quarter wave.
module vis_wave (
    input  wire              clk,
    input  wire [9:0]        phase,
    output wire signed [7:0] value,
    output reg  signed [9:0] fine
);
    reg [7:0] folded;
    reg       down1, down2;
    reg [8:0] size;
    assign value = fine[9:2];
    always @(posedge clk) begin
        folded <= phase[8] ? ~phase[7:0] : phase[7:0];
        down1 <= phase[9];
        down2 <= down1;
        fine <= down2 ? -$signed({1'b0, size}) : $signed({1'b0, size});
    end
    always @(posedge clk)
        case (folded)
            8'd0: size <= 9'd2; 8'd1: size <= 9'd5; 8'd2: size <= 9'd8; 8'd3: size <= 9'd11;
            8'd4: size <= 9'd14; 8'd5: size <= 9'd17; 8'd6: size <= 9'd20; 8'd7: size <= 9'd24;
            8'd8: size <= 9'd27; 8'd9: size <= 9'd30; 8'd10: size <= 9'd33; 8'd11: size <= 9'd36;
            8'd12: size <= 9'd39; 8'd13: size <= 9'd42; 8'd14: size <= 9'd45; 8'd15: size <= 9'd49;
            8'd16: size <= 9'd52; 8'd17: size <= 9'd55; 8'd18: size <= 9'd58; 8'd19: size <= 9'd61;
            8'd20: size <= 9'd64; 8'd21: size <= 9'd67; 8'd22: size <= 9'd70; 8'd23: size <= 9'd73;
            8'd24: size <= 9'd77; 8'd25: size <= 9'd80; 8'd26: size <= 9'd83; 8'd27: size <= 9'd86;
            8'd28: size <= 9'd89; 8'd29: size <= 9'd92; 8'd30: size <= 9'd95; 8'd31: size <= 9'd98;
            8'd32: size <= 9'd101; 8'd33: size <= 9'd104; 8'd34: size <= 9'd107; 8'd35: size <= 9'd110;
            8'd36: size <= 9'd113; 8'd37: size <= 9'd117; 8'd38: size <= 9'd120; 8'd39: size <= 9'd123;
            8'd40: size <= 9'd126; 8'd41: size <= 9'd129; 8'd42: size <= 9'd132; 8'd43: size <= 9'd135;
            8'd44: size <= 9'd138; 8'd45: size <= 9'd141; 8'd46: size <= 9'd144; 8'd47: size <= 9'd147;
            8'd48: size <= 9'd150; 8'd49: size <= 9'd153; 8'd50: size <= 9'd156; 8'd51: size <= 9'd159;
            8'd52: size <= 9'd162; 8'd53: size <= 9'd165; 8'd54: size <= 9'd168; 8'd55: size <= 9'd171;
            8'd56: size <= 9'd174; 8'd57: size <= 9'd177; 8'd58: size <= 9'd180; 8'd59: size <= 9'd182;
            8'd60: size <= 9'd185; 8'd61: size <= 9'd188; 8'd62: size <= 9'd191; 8'd63: size <= 9'd194;
            8'd64: size <= 9'd197; 8'd65: size <= 9'd200; 8'd66: size <= 9'd203; 8'd67: size <= 9'd206;
            8'd68: size <= 9'd209; 8'd69: size <= 9'd211; 8'd70: size <= 9'd214; 8'd71: size <= 9'd217;
            8'd72: size <= 9'd220; 8'd73: size <= 9'd223; 8'd74: size <= 9'd226; 8'd75: size <= 9'd228;
            8'd76: size <= 9'd231; 8'd77: size <= 9'd234; 8'd78: size <= 9'd237; 8'd79: size <= 9'd239;
            8'd80: size <= 9'd242; 8'd81: size <= 9'd245; 8'd82: size <= 9'd248; 8'd83: size <= 9'd251;
            8'd84: size <= 9'd253; 8'd85: size <= 9'd256; 8'd86: size <= 9'd259; 8'd87: size <= 9'd261;
            8'd88: size <= 9'd264; 8'd89: size <= 9'd267; 8'd90: size <= 9'd269; 8'd91: size <= 9'd272;
            8'd92: size <= 9'd275; 8'd93: size <= 9'd277; 8'd94: size <= 9'd280; 8'd95: size <= 9'd283;
            8'd96: size <= 9'd285; 8'd97: size <= 9'd288; 8'd98: size <= 9'd290; 8'd99: size <= 9'd293;
            8'd100: size <= 9'd296; 8'd101: size <= 9'd298; 8'd102: size <= 9'd301; 8'd103: size <= 9'd303;
            8'd104: size <= 9'd306; 8'd105: size <= 9'd308; 8'd106: size <= 9'd311; 8'd107: size <= 9'd313;
            8'd108: size <= 9'd316; 8'd109: size <= 9'd318; 8'd110: size <= 9'd321; 8'd111: size <= 9'd323;
            8'd112: size <= 9'd325; 8'd113: size <= 9'd328; 8'd114: size <= 9'd330; 8'd115: size <= 9'd333;
            8'd116: size <= 9'd335; 8'd117: size <= 9'd337; 8'd118: size <= 9'd340; 8'd119: size <= 9'd342;
            8'd120: size <= 9'd344; 8'd121: size <= 9'd347; 8'd122: size <= 9'd349; 8'd123: size <= 9'd351;
            8'd124: size <= 9'd353; 8'd125: size <= 9'd356; 8'd126: size <= 9'd358; 8'd127: size <= 9'd360;
            8'd128: size <= 9'd362; 8'd129: size <= 9'd365; 8'd130: size <= 9'd367; 8'd131: size <= 9'd369;
            8'd132: size <= 9'd371; 8'd133: size <= 9'd373; 8'd134: size <= 9'd375; 8'd135: size <= 9'd378;
            8'd136: size <= 9'd380; 8'd137: size <= 9'd382; 8'd138: size <= 9'd384; 8'd139: size <= 9'd386;
            8'd140: size <= 9'd388; 8'd141: size <= 9'd390; 8'd142: size <= 9'd392; 8'd143: size <= 9'd394;
            8'd144: size <= 9'd396; 8'd145: size <= 9'd398; 8'd146: size <= 9'd400; 8'd147: size <= 9'd402;
            8'd148: size <= 9'd404; 8'd149: size <= 9'd406; 8'd150: size <= 9'd408; 8'd151: size <= 9'd410;
            8'd152: size <= 9'd411; 8'd153: size <= 9'd413; 8'd154: size <= 9'd415; 8'd155: size <= 9'd417;
            8'd156: size <= 9'd419; 8'd157: size <= 9'd420; 8'd158: size <= 9'd422; 8'd159: size <= 9'd424;
            8'd160: size <= 9'd426; 8'd161: size <= 9'd427; 8'd162: size <= 9'd429; 8'd163: size <= 9'd431;
            8'd164: size <= 9'd433; 8'd165: size <= 9'd434; 8'd166: size <= 9'd436; 8'd167: size <= 9'd437;
            8'd168: size <= 9'd439; 8'd169: size <= 9'd441; 8'd170: size <= 9'd442; 8'd171: size <= 9'd444;
            8'd172: size <= 9'd445; 8'd173: size <= 9'd447; 8'd174: size <= 9'd448; 8'd175: size <= 9'd450;
            8'd176: size <= 9'd451; 8'd177: size <= 9'd453; 8'd178: size <= 9'd454; 8'd179: size <= 9'd456;
            8'd180: size <= 9'd457; 8'd181: size <= 9'd459; 8'd182: size <= 9'd460; 8'd183: size <= 9'd461;
            8'd184: size <= 9'd463; 8'd185: size <= 9'd464; 8'd186: size <= 9'd465; 8'd187: size <= 9'd467;
            8'd188: size <= 9'd468; 8'd189: size <= 9'd469; 8'd190: size <= 9'd470; 8'd191: size <= 9'd472;
            8'd192: size <= 9'd473; 8'd193: size <= 9'd474; 8'd194: size <= 9'd475; 8'd195: size <= 9'd476;
            8'd196: size <= 9'd477; 8'd197: size <= 9'd478; 8'd198: size <= 9'd480; 8'd199: size <= 9'd481;
            8'd200: size <= 9'd482; 8'd201: size <= 9'd483; 8'd202: size <= 9'd484; 8'd203: size <= 9'd485;
            8'd204: size <= 9'd486; 8'd205: size <= 9'd487; 8'd206: size <= 9'd488; 8'd207: size <= 9'd489;
            8'd208: size <= 9'd489; 8'd209: size <= 9'd490; 8'd210: size <= 9'd491; 8'd211: size <= 9'd492;
            8'd212: size <= 9'd493; 8'd213: size <= 9'd494; 8'd214: size <= 9'd495; 8'd215: size <= 9'd495;
            8'd216: size <= 9'd496; 8'd217: size <= 9'd497; 8'd218: size <= 9'd498; 8'd219: size <= 9'd498;
            8'd220: size <= 9'd499; 8'd221: size <= 9'd500; 8'd222: size <= 9'd500; 8'd223: size <= 9'd501;
            8'd224: size <= 9'd501; 8'd225: size <= 9'd502; 8'd226: size <= 9'd503; 8'd227: size <= 9'd503;
            8'd228: size <= 9'd504; 8'd229: size <= 9'd504; 8'd230: size <= 9'd505; 8'd231: size <= 9'd505;
            8'd232: size <= 9'd506; 8'd233: size <= 9'd506; 8'd234: size <= 9'd507; 8'd235: size <= 9'd507;
            8'd236: size <= 9'd507; 8'd237: size <= 9'd508; 8'd238: size <= 9'd508; 8'd239: size <= 9'd508;
            8'd240: size <= 9'd509; 8'd241: size <= 9'd509; 8'd242: size <= 9'd509; 8'd243: size <= 9'd509;
            8'd244: size <= 9'd510; 8'd245: size <= 9'd510; 8'd246: size <= 9'd510; 8'd247: size <= 9'd510;
            8'd248: size <= 9'd510; 8'd249: size <= 9'd511; 8'd250: size <= 9'd511; 8'd251: size <= 9'd511;
            8'd252: size <= 9'd511; 8'd253: size <= 9'd511; 8'd254: size <= 9'd511; 8'd255: size <= 9'd511;
        endcase
endmodule
