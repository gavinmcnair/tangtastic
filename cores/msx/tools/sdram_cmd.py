# Used by make_rtl.py: the SDRAM command, mask and address registers without hold paths.
# Gowin can put a register in a pad's I/O cell only if nothing but the pad reads it, so a
# register that keeps its value (feedback) or shares an odd clock enable stays in fabric.
# The SDRAM takes address, bank and mask only with a command, in the cycles after
# ff_sdr_seq 000 and 010; upstream's other cycles are NOP.
def rewrite(t, sub):
    t = sub(t, """            3'b010:
                if( SdrSta[2] == 1 ) begin
                    if( SdrSta[0] == 0 ) begin
                        SdrCmd <= SdrCmd_rd;            //-- "100"(cpu read) / "110"(vdp read)
                    end
                    else begin
                        SdrCmd <= SdrCmd_wr;            //-- "101"(cpu write) / "111"(vdp write)
                    end
                end
            3'b011:
                SdrCmd <= SdrCmd_xx;
            default: ;
                //null;
        endcase""", """            3'b010:
                if( SdrSta[2] == 1 ) begin
                    if( SdrSta[0] == 0 ) begin
                        SdrCmd <= SdrCmd_rd;            //-- "100"(cpu read) / "110"(vdp read)
                    end
                    else begin
                        SdrCmd <= SdrCmd_wr;            //-- "101"(cpu write) / "111"(vdp write)
                    end
                end
                else begin
                    SdrCmd <= SdrCmd_xx;                 // msx port: was "keep" (the NOP of 001)
                end
            3'b011:
                SdrCmd <= SdrCmd_xx;
            default:
                SdrCmd <= SdrCmd_xx;                     // msx port: was "keep" (the NOP of 011)
        endcase""")
    # data masks: all ones except in the column cycle of a read or write
    a = t.index("""    always @ ( posedge clk_108m ) begin
        case (ff_sdr_seq)
            3'b000: begin
                SdrUdq <= 1;""")
    b = t.index("""    always @ ( posedge clk_108m ) begin
        case (ff_sdr_seq)
            3'b000: begin
                if( SdrSta[2] == 0 ) begin""")
    dqm = t[a:b]
    dqm = sub(dqm, """    always @ ( posedge clk_108m ) begin
        case (ff_sdr_seq)
            3'b000: begin
                SdrUdq <= 1;
                SdrLdq <= 1;
                SdrHUdq <= 1;
                SdrHLdq <= 1;
            end
""", """    always @ ( posedge clk_108m ) begin
        // msx port: masked unless the column cycle of an access says otherwise (was: kept)
        SdrUdq <= 1;
        SdrLdq <= 1;
        SdrHUdq <= 1;
        SdrHLdq <= 1;
        case (ff_sdr_seq)
""")
    dqm = sub(dqm, """            3'b011: begin
                SdrUdq <= 1;
                SdrLdq <= 1;
                SdrHUdq <= 1;
                SdrHLdq <= 1;
            end
""", "")
    t = t[:a] + dqm + t[b:]
    # address: row (or mode word) in 000, column in every other cycle
    t = sub(t, """        case (ff_sdr_seq)
            3'b000: begin
                if( SdrSta[2] == 0 ) begin""", """        if( ff_sdr_seq == 3'b000 ) begin             // msx port: was a case with hold
                if( SdrSta[2] == 0 ) begin""")
    t = sub(t, """            3'b010: begin                                                                             //-- set [column address]
                SdrAdr[10:8] <= 3'b100;""", """        else begin                                                                                    //-- set [column address]
                SdrAdr[10:8] <= 3'b100;""")
    a = t.index("else begin                                                                                    //-- set [column address]")
    end_old = """            end
            default: ; //null;
        endcase
    end
"""
    b = t.index(end_old, a)
    t = t[:b] + """        end
    end
""" + t[b + len(end_old):]
    return t
