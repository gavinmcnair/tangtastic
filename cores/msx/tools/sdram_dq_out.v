    // msx port: data and output enable registers (upstream: one tristate register, SdrDat).
    // The pins are driven only in the cycle of the write command, as before.
    always @ ( posedge clk_108m ) begin
        dq_oen <= { 32{ ~( ff_sdr_seq == 3'b010 && SdrSta[2] == 1 && SdrSta[0] == 1 ) } };
        if( video_dlclk == 0 ) begin
            dq_out <= { mapper_din, mapper_din, mapper_din, mapper_din };   //-- "101"(cpu write)
        end
        else begin
            dq_out <= { vram_din, vram_din, vram_din, vram_din };           //-- "111"(vdp write)
        end
    end

