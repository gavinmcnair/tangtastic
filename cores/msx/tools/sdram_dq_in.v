    // msx port: both read latches take dq_in, the registered sample of the pads, once, at
    // the end of ff_sdr_seq 6. dq_in then holds what the pads showed at the end of
    // ff_sdr_seq 5: the second clk_108m edge after the one that follows the chip's READ
    // edge (sim/sdram_timing.sh, msx.sdc). Upstream sampled the pads through fabric logic
    // at the end of 5 and again at the end of 6, the second time after the chip had stopped
    // driving; the CPU and the VDP get their value at the same edge as before.
    always @ ( posedge clk_108m ) begin
        if( ff_sdr_seq_6 == 1 ) begin
            if( SdrSta_4 == 1 ) begin                        //-- read cpu
`ifndef SDRAM_32
                if( sdram_addr[0] == 0 ) begin
                    RamDbi <= dq_in[7:0];
                end
                else begin
                    RamDbi <= dq_in[15:8];
                end
`else
                if( sdram_addr[1:0] == 2'b00 )
                    RamDbi <= dq_in[7:0];
                else if( sdram_addr[1:0] == 2'b01 )
                    RamDbi <= dq_in[15:8];
                else if( sdram_addr[1:0] == 2'b10 )
                    RamDbi <= dq_in[23:16];
                else
                    RamDbi <= dq_in[31:24];
`endif
            end
        end
    end


    //-- Data read latch for VDP
    always @ ( posedge clk_108m ) begin
            if( ff_sdr_seq_6 == 1 ) begin
                if( SdrSta == 3'b110 ) begin                        //-- read vdp
                    vram_dout <= { dq_in[15:8], dq_in[7:0] };
                end
            end
    end

