//--------------------------------------------------------------------------------------------------------
// The loader's copy of NanoMig's src/misc/sd_rw.v, changed in one way: sectors
// written one after another go to the card as one multiple block write (CMD25),
// which cards store far faster than single blocks (CMD24). Nothing outside this
// module changes: each sector is still asked for and answered on its own, after
// the card has accepted it and is no longer busy.
//  - the first sector of a run is a single block write, as before
//  - a write of the following sector starts a CMD25, which is left open
//  - while open, the next sector in order is sent as the next block
//  - any other request, or STREAM_IDLE clocks without one, stops it (CMD12 and
//    the card's busy time) before anything else happens
//  - a block refused in an open write: stop first, so the blocks accepted before
//    are kept, then fail that sector as before (the card is initialised again)
// STREAM = 0 gives the old behaviour.
//--------------------------------------------------------------------------------------------------------
// Module  : sd_rw
// Type    : synthesizable, IP's top
// Standard: Verilog 2001 (IEEE1364-2001)
// Function: A SD-host to initialize SD-card and read or write sector
//           Support CardType   : SDv1.1 , SDv2  or SDHCv2
//--------------------------------------------------------------------------------------------------------

module sd_rw # (
    parameter [2:0] CLK_DIV = 3'd2,
    parameter       SIMULATE = 0,
    // write busy timeout in SD clocks (~1 s; adjust to the real sdclk). Spec: 250 ms, Linux uses 3 s
    parameter [25:0] WBUSY_TMO = 26'd12500000,
    // after a failed write the card state is unknown -> re-initialise it
    parameter       REINIT_ON_WERR = 1,
    // R1 status bits of CMD24 that abort the write (OUT_OF_RANGE, ADDRESS_ERROR, WP_VIOLATION,
    // CARD_IS_LOCKED, COM_CRC_ERROR, ILLEGAL_COMMAND, ERROR). 0 disables the check
    parameter [31:0] R1_ERR_MASK = 32'hC6C80000,
    parameter       STREAM = 1,
    // clocks an open multiple block write waits for its next sector: 5 ms
    parameter [23:0] STREAM_IDLE = 24'd371250
) (
    // rstn active-low, 1:working, 0:reset
    input wire	       rstn,
    // clock
    input wire	       clk,
    // SDcard signals (connect to SDcard), this design do not use sddat1~sddat3.
    output wire	       sdclk,
`ifdef VERILATOR
    output	       sdcmd,
    input	       sdcmd_in,
    output [3:0]       sddat,
    input [3:0]	       sddat_in,
`else
    inout	       sdcmd, 
    inout [3:0]	       sddat,
`endif   
   
    // show card status
    output wire [ 3:0] card_stat, // show the sdcard initialize status
    output reg [ 1:0]  card_type, // 0=UNKNOWN    , 1=SDv1    , 2=SDv2  , 3=SDHCv2
    // user read sector command interface (sync with clk)
    input wire	       rstart, 
    input wire	       wstart, 
    input wire [31:0]  sector,
    output wire	       rbusy,
    output wire	       rdone,
    // sector data output interface (sync with clk)
    output reg	       outen,    // when outen=1, a byte of sector content is read out from outbyte
    output reg [ 8:0]  outaddr,  // outaddr from 0 to 511, because the sector size is 512
    input  [ 7:0]      inbyte,   // a byte to write sector content
    output reg [ 7:0]  outbyte,  // a byte of read sector content
    // write failed (refused, no/negative CRC status, timeout). Valid when rbusy=0,
    // cleared by the next rstart/wstart
    output reg         wr_err,
    // audio: the data of the read just ending did not match its CRC; set
    // before rdone, cleared by the next transfer
    output reg         rd_err
);

reg sddatoe;
reg [3:0] sddatout;  
   
// sdcmd tri-state driver
`ifdef VERILATOR
assign sddat = sddatoe ? sddatout : 4'b1111;
wire [3:0] sddatin = sddatoe ? 4'b1111 : sddat_in;
`else
assign sddat = sddatoe ? sddatout : 4'bzzzz;
wire [3:0] sddatin = sddatoe ? 4'b1111 : sddat;
`endif
   
initial {outen, outaddr, outbyte} = 0;

localparam [1:0] UNKNOWN = 2'd0,      // SD card type
                 SDv1    = 2'd1,
                 SDv2    = 2'd2,
                 SDHCv2  = 2'd3;

localparam [15:0] FASTCLKDIV = CLK_DIV;
localparam [15:0] SLOWCLKDIV = (FASTCLKDIV+1) * (SIMULATE ? 16'd5 : 16'd48);

localparam integer CLKDIV_WIDTH = $clog2(SLOWCLKDIV + 1);

reg        start  = 1'b0;
reg [15:0] precnt = 0;
reg [ 5:0] cmd    = 0;
reg [31:0] arg    = 0;
reg [15:0] clkdiv = SLOWCLKDIV;
reg [31:0] sectoraddr = 0;

wire       busy, done, timeout, syntaxe;
wire[31:0] resparg;

reg        sdv1_maybe = 1'b0;
reg [ 2:0] cmd8_cnt   = 0;
reg [15:0] rca = 0;

localparam [4:0] CMD0      = 5'd0,
                 CMD8      = 5'd1,   // interface condition commands
                 CMD55_41  = 5'd2,   // ACMD ...
                 ACMD41    = 5'd3,   // ... read OCR
                 CMD2      = 5'd4,   // read CID
                 CMD3      = 5'd5,   // get RCA
                 CMD7      = 5'd6,   // select card
                 CMD55_6   = 5'd7,   // ACMD ...
                 READY     = 5'd8,   // was CMD17
                 ACMD6     = 5'd9,   // ... read OCR
                 CMD16     = 5'd10,
                 CMD17     = 5'd11,
                 READING   = 5'd12,
                 CMD24     = 5'd13,   // CMD24 or CMD25: see "multi"
                 WRITING   = 5'd14,
                 OPEN      = 5'd16,   // a multiple block write waiting for its next sector
                 CMD12     = 5'd17,   // stopping it
                 STOPBUSY  = 5'd18;   // the card storing what it was given

reg [4:0] sdcmd_stat = CMD0;

reg        multi = 1'b0;      // the write under way is a multiple block write
reg        stop_fail = 1'b0;  // stopping because a block failed
reg [31:0] wsector = 0;       // the sector being written
reg [31:0] next_sector = 0;   // the one after the last written
reg        next_valid = 1'b0;
reg [23:0] idle_cnt = 0;
reg [1:0]  stop_tries = 0;
reg [25:0] busy_cnt = 0;

wire idle_state = (sdcmd_stat == READY) || (sdcmd_stat == OPEN);
// the sector asked for is the one after the last written
wire in_order = next_valid && (sector == next_sector);

localparam [3:0] RWAIT    = 4'd0,
                 RDATA    = 4'd1,
                 RCRC     = 4'd2,
                 RTAIL    = 4'd3,
                 DONE     = 4'd4,
                 RTIMEOUT = 4'd5,
		 WDATA    = 4'd6,
		 WCRC     = 4'd7,
		 WWAITACK = 4'd8,
		 WACK     = 4'd9,
		 WWAIT    = 4'd10,
		 WERR     = 4'd11;
   

reg [3:0] sddat_stat = RWAIT;

// Largest timeout is WBUSY_TMO SD clock edges (26 bits).
reg [25:0] ridx   = 0;
reg [15:0] data_crc[4];     // crc's calculated from data
reg [15:0] read_crc[4];     // crc's received from card
reg [3:0] wdata;   
reg [3:0] wack;
reg       wfail;      // card reported CRC/write error in its CRC status token
reg       werr_done;  // one clk pulse: a failed write also ends with rdone (wr_err tells which)
   
   
// busy from the moment of a request, not from the clock after: sd_card.v must
// not hand over a second request while one waits, as one does here while an open
// write is being stopped
assign     rbusy  = !idle_state || rstart || wstart;
assign     rdone  = (((sdcmd_stat == READING) || (sdcmd_stat == WRITING)) && (sddat_stat==DONE)) || werr_done;

// to the outside an open or closing write is a ready card
assign card_stat = (sdcmd_stat[4]) ? READY[3:0] : sdcmd_stat[3:0];

function  [15:0] CalcCrc16;
    input [15:0] crc;
    input [ 0:0] inbit;
begin
    CalcCrc16 = {crc[14:0],crc[15]^inbit} ^ {3'b0,crc[15]^inbit,6'b0,crc[15]^inbit,5'b0};
end
endfunction

// sd clk enable signals
wire ena_n, ena_p;   
   
sdcmd_ctrl #(
    .CLKDIV_WIDTH(CLKDIV_WIDTH)
) u_sdcmd_ctrl (
    .rstn        ( rstn         ),
    .clk         ( clk          ),
    .sdclk       ( sdclk        ),
    .sdcmd       ( sdcmd        ),
`ifdef VERILATOR
    .sdcmd_in    ( sdcmd_in     ),
`endif   
    .ena_n       ( ena_n        ),
    .ena_p       ( ena_p        ),
    .clkdiv      ( clkdiv[CLKDIV_WIDTH-1:0] ),
    .start       ( start        ),
    .precnt      ( precnt       ),
    .cmd         ( cmd          ),
    .arg         ( arg          ),
    .busy        ( busy         ),
    .done        ( done         ),
    .timeout     ( timeout      ),
    .syntaxe     ( syntaxe      ),
    .resparg     ( resparg      )
);


task set_cmd;
    input [ 0:0] _start;
    input [15:0] _precnt;
    input [ 5:0] _cmd;
    input [31:0] _arg;
//task automatic set_cmd(input _start, input[15:0] _precnt='0, input[5:0] _cmd='0, input[31:0] _arg='0 );
begin
    start  <= _start;
    precnt <= _precnt;
    cmd    <= _cmd;
    arg    <= _arg;
end
endtask

// write failed: flag it and bring the card back to a known state
task reinit;
begin
    next_valid <= 1'b0;
    clkdiv <= SLOWCLKDIV; card_type <= UNKNOWN; sdv1_maybe <= 1'b0;
    cmd8_cnt <= 0; rca <= 0;
    sdcmd_stat <= CMD0;
end
endtask

// a stop that did not work: the card is initialised again. A request waiting for
// the stop is then served; only a stop after a failed block fails a sector.
task stop_broken;
begin
    if(stop_fail)
        write_failed;
    else
        reinit;
end
endtask

task stop_stream;
begin
    set_cmd(1, 8, 12, 'h00000000);
    stop_tries <= 0;
    sdcmd_stat <= CMD12;
end
endtask

task write_failed;
begin
    wr_err <= 1'b1;
    werr_done <= 1'b1;
    next_valid <= 1'b0;
    stop_fail <= 1'b0;
    if(REINIT_ON_WERR) begin
        clkdiv <= SLOWCLKDIV; card_type <= UNKNOWN; sdv1_maybe <= 1'b0;
        cmd8_cnt <= 0; rca <= 0;
        sdcmd_stat <= CMD0;
    end else
        sdcmd_stat <= READY;
end
endtask

always @ (posedge clk or negedge rstn)
    if(~rstn) begin
        set_cmd(0,0,0,0);
        clkdiv      <= SLOWCLKDIV;
        sectoraddr  <= 0;
        rca         <= 0;
        sdv1_maybe  <= 1'b0;
        card_type   <= UNKNOWN;
        sdcmd_stat  <= CMD0;
        cmd8_cnt    <= 0;
        wr_err      <= 1'b0;
        werr_done   <= 1'b0;
        multi       <= 1'b0;
        stop_fail   <= 1'b0;
        next_valid  <= 1'b0;
        idle_cnt    <= 0;
        busy_cnt    <= 0;
        stop_tries  <= 0;
    end else begin
        set_cmd(0,0,0,0);
        werr_done   <= 1'b0;
        if(sdcmd_stat == READING || sdcmd_stat == WRITING) begin
	    // the question is: Do we also want to retry a failed
	    // write? If this happens repeatedly it may wear out the
	    // SD card. So for now i'd say: No retry on write!	   
            if(sddat_stat==RTIMEOUT) begin
                set_cmd(1, 96, 17, sectoraddr);   // retry read
                sdcmd_stat <= CMD17;
            end else if(sddat_stat==DONE) begin
                if(sdcmd_stat == WRITING) begin
                    next_sector <= wsector + 32'd1;
                    next_valid <= 1'b1;
                end
                idle_cnt <= 0;
                sdcmd_stat <= (sdcmd_stat == WRITING && multi) ? OPEN : READY;
            end else if(sddat_stat==WERR) begin  // don't retry write
                if(multi) begin
                    stop_fail <= 1'b1;
                    stop_stream;
                end else
                    write_failed;
            end
        end else if(sdcmd_stat == STOPBUSY) begin
            if(ena_p) begin
                busy_cnt <= busy_cnt + 26'd1;
                // eight clocks for the card to show it is busy, then until it is not
                if(busy_cnt >= 26'd8 && sddatin[0]) begin
                    if(stop_fail)
                        write_failed;
                    else
                        sdcmd_stat <= READY;
                end else if(busy_cnt > WBUSY_TMO)
                    stop_broken;
            end
        end else if(~busy) begin
            case(sdcmd_stat)
                CMD0    :   set_cmd(1, (SIMULATE?512:64000),  0,  'h00000000);
                CMD8    :   set_cmd(1,                 512 ,  8,  'h000001aa);
                CMD55_41:   set_cmd(1,                 512 , 55,  'h00000000);
                ACMD41  :   set_cmd(1,                 256 , 41,  'h40100000);
                CMD2    :   set_cmd(1,                 256 ,  2,  'h00000000);
                CMD3    :   set_cmd(1,                 256 ,  3,  'h00000000);
                CMD7    :   set_cmd(1,                 256 ,  7, {rca,16'h0});
                CMD55_6 :   set_cmd(1,                 256 , 55, {rca,16'h0});
                ACMD6   :   set_cmd(1,                 256 ,  6,  'h00000002);
                CMD16   :   set_cmd(1, (SIMULATE?512:64000), 16,  'h00000200);
                READY   :   if(rstart || wstart) begin 
                                set_cmd(1, 96, rstart?17:((STREAM && in_order)?25:24), (card_type==SDHCv2) ? sector : (sector<<9) );
                                sectoraddr <= (card_type==SDHCv2) ? sector : (sector<<9);
                                sdcmd_stat <= rstart?CMD17:CMD24;
                                multi <= !rstart && STREAM && in_order;
                                wsector <= sector;
                                if(!rstart) next_valid <= 1'b0;
                                wr_err <= 1'b0;
		            end
                OPEN    :   if(rstart || wstart) begin
                                if(!rstart && in_order) begin
                                    wsector <= sector;
                                    next_valid <= 1'b0;
                                    wr_err <= 1'b0;
                                    sdcmd_stat <= WRITING;   // the next block, no command
                                end else
                                    stop_stream;             // the request waits
                            end else if(idle_cnt >= STREAM_IDLE)
                                stop_stream;
                            else
                                idle_cnt <= idle_cnt + 24'd1;
            endcase
        end else if(done) begin
            case(sdcmd_stat)
                CMD0    :   sdcmd_stat <= CMD8;
                CMD8    :   if(~timeout && ~syntaxe && resparg[7:0]==8'haa) begin
                                sdcmd_stat <= CMD55_41;
                            end else if(timeout) begin
                                cmd8_cnt <= cmd8_cnt + 3'd1;
                                if (cmd8_cnt == 3'b111) begin
                                    sdv1_maybe <= 1'b1;
                                    sdcmd_stat <= CMD55_41;
                                end
                            end
                CMD55_41:   if(~timeout && ~syntaxe)
                                sdcmd_stat <= ACMD41;
                ACMD41  :   if(~timeout && ~syntaxe && resparg[31]) begin
                                card_type <= sdv1_maybe ? SDv1 : (resparg[30] ? SDHCv2 : SDv2);
                                sdcmd_stat <= CMD2;
                            end else begin
                                sdcmd_stat <= CMD55_41;
                            end
                CMD2    :   if(~timeout && ~syntaxe)
                                sdcmd_stat <= CMD3;
                CMD3    :   if(~timeout && ~syntaxe) begin
                                rca <= resparg[31:16];
                                sdcmd_stat <= CMD7;
                            end
                CMD7    :   if(~timeout && ~syntaxe) begin
                                clkdiv  <= FASTCLKDIV;
                                sdcmd_stat <= CMD55_6;
                            end
                CMD55_6:   if(~timeout && ~syntaxe)
                                sdcmd_stat <= ACMD6;
                ACMD6   :   if(~timeout && ~syntaxe)
                                sdcmd_stat <= CMD16;
                            else
                                sdcmd_stat <= CMD55_6;
                CMD16   :   if(~timeout && ~syntaxe)
                                sdcmd_stat <= READY;
                CMD24   :   if(~timeout && ~syntaxe && !(resparg & R1_ERR_MASK))
                                sdcmd_stat <= WRITING;
                            else
                                write_failed;   // was: stuck in CMD24 forever
                CMD17   :   if(~timeout && ~syntaxe)
                                sdcmd_stat <= READING;
                            else
                                set_cmd(1, 128, 17, sectoraddr);   // retry
                CMD12   :   if(~timeout && ~syntaxe) begin
                                busy_cnt <= 0;
                                sdcmd_stat <= STOPBUSY;
                            end else if(stop_tries != 2'd2) begin
                                // giving up loses blocks already answered for
                                stop_tries <= stop_tries + 2'd1;
                                set_cmd(1, 128, 12, 'h00000000);
                            end else
                                stop_broken;
                default :
		  ;	      
            endcase
        end
    end

integer i;   
   
always @ (posedge clk or negedge rstn)
    if(~rstn) begin
        outen   <= 1'b0;
        outaddr <= 0;
        outbyte <= 0;
        sddat_stat <= RWAIT;
        ridx    <= 0;
        sddatoe <= 0;
        sddatout <= 4'd15;       
        wfail   <= 1'b0;
        rd_err  <= 1'b0;
    end else begin
        outen   <= 1'b0;
        if(sdcmd_stat!=WRITING && sdcmd_stat!=CMD17 && sdcmd_stat!=READING ) begin
 	    // neither writing, nor reading nor waiting for read data -> stay in RWAIT state
            sddat_stat <= RWAIT;
            ridx   <= 0;
        end else begin
            case(sddat_stat)
                RWAIT   : begin
		    // received a write command
		    if(sdcmd_stat == WRITING) begin
		        // data is written on the falling sd clock
		        if(ena_n && ridx < 8)
		           ridx <= ridx + 1;   // Nwr: pause after the response (spec: >= 2 SD clocks)
		        else if(ena_n) begin
                           sddat_stat <= WDATA;
                           wfail  <= 1'b0;
		       
                           for(i=0;i<4;i=i+1) data_crc[i] <= 16'h0000;
                           ridx   <= 0;
                           outaddr<= 0;
			   
		           { sddatoe, sddatout } <= 5'b10000;      // drive data output and send start bit 
			end
		    end 
		   
		    // data is being read on the rising sd clock
		    else if(ena_p) begin
		       // This only starts after read command has been sent
                       if(~sddatin[0]) begin
                          sddat_stat <= RDATA;
                          ridx   <= 0;
                          for(i=0;i<4;i=i+1) data_crc[i] <= 16'h0000;
                       end else begin
			  // according to SD datasheet, 1ms is
			  // enough to wait for DAT result, here, we
			  // set timeout to 1000000 clock cycles =
			  // 80ms (when SDCLK=12.5MHz)
                          if(ridx > 1000000) sddat_stat <= RTIMEOUT;
                          ridx   <= ridx + 1;
		       end
                    end
                end // case: RWAIT
	      
	        // data is being written on the falling sd clock
	        WDATA : if(ena_n) begin
		   // Data is being received as bytes but written to sd card
		   // in 4-bit chunks.		   
                    if(ridx[0] == 1'b0) begin
                       for(i=0;i<4;i=i+1) 
			  data_crc[i] <= CalcCrc16(data_crc[i], inbyte[i+4]);
		       sddatout <= inbyte[7:4];		       
		       wdata <= inbyte[3:0];
		    end else begin
                       for(i=0;i<4;i=i+1) 
			 data_crc[i] <= CalcCrc16(data_crc[i], wdata[i]);
		       sddatout <= wdata;
                       outaddr<= ridx[9:1]+9'd1;
		    end
		     
                    if(ridx >= 128*8-1) begin
                        sddat_stat <= WCRC;
                        ridx   <= 0; 
                    end else begin
                        ridx   <= ridx + 1;
                    end
		end
	      
	        // data CRC is being written on the falling sd clock
	        WCRC : if(ena_n) begin
                   outaddr <= 9'd0;

		   if(ridx < 2*8)
		     for(i=0;i<4;i=i+1) 
		       sddatout[i] <= data_crc[i][4'd15 - ridx[3:0]];
		   else if(ridx == 2*8)
		     sddatout <= 4'hf;		   
		   else // ridx == 2*8+1
                     sddatoe <= 0;	// stop driving data output
		   
                    if(ridx >= 2*8+1) begin
                        sddat_stat <= WWAITACK;
                        ridx   <= 0; 
                    end else begin
                        ridx   <= ridx + 1;
                    end
		end

	        // wait to read ack on rising sd clock edge
	        WWAITACK : if(ena_p) begin
		   if(sddatin[0] == 0) begin
		      sddat_stat <= WACK;
                      ridx   <= 0; 
		   end else if(ridx > 4096) begin
		      sddat_stat <= WERR;   // no CRC status token
		      ridx   <= 0; 
		   end else begin
                      ridx   <= ridx + 1;
		   end
		end
	      
	        // read ack on rising sd clock edge
	        WACK : if(ena_p) begin
                    wack[ridx[1:0]] <= sddatin[0];
                    if(ridx >= 4-1) begin
                        sddat_stat <= WWAIT;
                        wfail  <= (wack[2:0] != 3'b010);   // 010 = data accepted
                        ridx   <= 0; 
                    end else begin
                        ridx   <= ridx + 1;
                    end
		end

	        // wait for not busy on rising sd clock edge
	        WWAIT : if(ena_p) begin
		   // wait for not being busy anymore
		   if(sddatin[0] == 1) begin
		      sddat_stat <= wfail ? WERR : RTAIL;   // wfail: card rejected the block
                      ridx   <= 0; 
		   end else if(ridx > WBUSY_TMO) begin
		      sddat_stat <= WERR;   // busy timeout
		      ridx   <= 0; 
		   end else begin
                      ridx   <= ridx + 1;
		   end
		end 

	        // read the payload itself on rising sd clock edge
                RDATA : if(ena_p) begin
		    if(ridx[0]) outbyte[3:0] <= sddatin;
		    else        outbyte[7:4] <= sddatin;
                    for(i=0;i<4;i=i+1) data_crc[i] <= CalcCrc16(data_crc[i], sddatin[i]);
		   
                    if(ridx[0] == 1) begin
                        outen  <= 1'b1;
                        outaddr<= ridx[9:1];
                    end
                    if(ridx >= 128*8-1) begin
                        sddat_stat <= RCRC;
                        ridx   <= 0; 
                        for(i=0;i<4;i=i+1) read_crc[i] <= 16'h0000;
                    end else begin
                        ridx   <= ridx + 1;
                    end
                end // if (ena_p)

	        // read CRC bits on rising sd clock edge
                RCRC : if(ena_p) begin
                   outaddr <= 9'd0;		   
                   for(i=0;i<4;i=i+1) begin
		      read_crc[i][4'd15 - ridx[3:0]] <= sddatin[i];
		   end
		   
                   if(ridx >= 2*8-1) begin
                        sddat_stat <= RTAIL;
                        ridx   <= 0; 
                    end else begin
                        ridx   <= ridx + 1;
		    end
		end // if (ena_p)

	        // wait 64 bits after data transfer ... TODO: check why exactly
                RTAIL   : if(ena_p) begin
                   if (ridx == 1) begin
		      // the data's CRC against the card's, line by line
		      rd_err <= sdcmd_stat != WRITING &&
		                (data_crc[0] != read_crc[0] || data_crc[1] != read_crc[1] ||
		                 data_crc[2] != read_crc[2] || data_crc[3] != read_crc[3]);
	           end		       
                   if (ridx >= 8*8-1) begin
                      sddat_stat <= DONE;
		   end
                   ridx   <= ridx + 1;
                end
	      
            endcase
        end
    end


endmodule

