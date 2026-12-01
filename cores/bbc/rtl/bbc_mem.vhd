-- The BBC core's memory in the Tang Nano 20K's SDRAM.
--
-- A cut down form of upstream src/gowin/tang20k/src/mem_tang_20k.vhd
-- (Dominic Beesley, David Banks), using upstream's SDRAM controller
-- unchanged: the same clock crossing and address mapping. Differences:
--   * the ROMs are written by bbc_rom_loader (Verilog) instead of upstream's
--     bootstrap, and nothing is kept in block RAM;
--   * the controller may refresh while the machine is held in reset.

library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_unsigned.all;
use ieee.numeric_std.all;

entity bbc_mem is
    port(
        CLK_96            : in    std_logic;
        CLK_96_P          : in    std_logic;
        CLK_48            : in    std_logic;
        rst_n             : in    std_logic;
        ready             : out   std_logic;
        refresh           : in    std_logic;

        -- the core
        core_A_stb        : in    std_logic;
        core_A            : in    std_logic_vector (18 downto 0);
        core_Din          : in    std_logic_vector (7 downto 0);
        core_Dout         : out   std_logic_vector (7 downto 0);
        core_nCS          : in    std_logic;
        core_nWE_long     : in    std_logic;
        core_nOE          : in    std_logic;

        -- the ROM loader, in charge while rom_busy
        rom_busy          : in    std_logic;
        rom_addr          : in    std_logic_vector (18 downto 0);
        rom_data          : in    std_logic_vector (7 downto 0);
        rom_stb           : in    std_logic;
        rom_we_n          : in    std_logic;

        O_sdram_clk       : out   std_logic;
        O_sdram_cke       : out   std_logic;
        O_sdram_cs_n      : out   std_logic;
        O_sdram_cas_n     : out   std_logic;
        O_sdram_ras_n     : out   std_logic;
        O_sdram_wen_n     : out   std_logic;
        IO_sdram_dq       : inout std_logic_vector(31 downto 0);
        O_sdram_addr      : out   std_logic_vector(10 downto 0);
        O_sdram_ba        : out   std_logic_vector(1 downto 0);
        O_sdram_dqm       : out   std_logic_vector(3 downto 0)
        );
end bbc_mem;

architecture rtl of bbc_mem is

    signal i_sdram_cyc    : std_logic;
    signal i_sdram_we     : std_logic;
    signal i_sdram_addr   : std_logic_vector(22 downto 0);
    signal i_sdram_dout   : std_logic_vector(7 downto 0);
    signal i_sdram_busy   : std_logic;

    signal i_A            : std_logic_vector(18 downto 0);
    signal i_Din          : std_logic_vector(7 downto 0);
    signal i_A_stb        : std_logic;
    signal i_nWE_long     : std_logic;
    signal i_nCS          : std_logic;

    signal ctl_reset_i    : std_logic;
    signal ctl_cyc_i      : std_logic;
    signal ctl_we_i       : std_logic;
    signal ctl_rfsh_i     : std_logic;

begin

    i_A        <= rom_addr  when rom_busy = '1' else core_A;
    i_Din      <= rom_data  when rom_busy = '1' else core_Din;
    i_A_stb    <= rom_stb   when rom_busy = '1' else core_A_stb;
    i_nWE_long <= rom_we_n  when rom_busy = '1' else core_nWE_long;
    i_nCS      <= '0'       when rom_busy = '1' else core_nCS;

    core_Dout  <= i_sdram_dout;

    -- Synchronise SD Ram control inputs to 96MHz clock
    process(CLK_96)
    begin
        if rising_edge(CLK_96) then
            ctl_reset_i  <= not rst_n;
            ctl_cyc_i    <= i_sdram_cyc;
            ctl_we_i     <= i_sdram_we;
            ctl_rfsh_i   <= refresh;
        end if;
    end process;

    sdram_ctl : entity work.sdramctl
    generic map (
        CLOCKSPEED  => 96000000,
        T_CAS_EXTRA => 1,

        -- SDRAM geometry
        LANEBITS    => 2,
        BANKBITS    => 2,
        ROWBITS     => 11,
        COLBITS     => 8,

        -- SDRAM speed
        trp             => 15 ns,    -- precharge
        trcd            => 15 ns,    -- active to read/write
        trc             => 60 ns,    -- active to active time
        trfsh           => 1.8 us,   -- refresh no more often than this
        trfc            => 63 ns     -- refresh cycle time
        )
    port map (
        Clk          => CLK_96,

        sdram_DQ_io  => IO_sdram_dq,
        sdram_A_o    => O_sdram_addr,
        sdram_BS_o   => O_sdram_ba,
        sdram_CKE_o  => O_sdram_cke,
        sdram_nCS_o  => O_sdram_cs_n,
        sdram_nRAS_o => O_sdram_ras_n,
        sdram_nCAS_o => O_sdram_cas_n,
        sdram_nWE_o  => O_sdram_wen_n,
        sdram_DQM_o  => O_sdram_dqm,

        ctl_rfsh_i   => ctl_rfsh_i,
        ctl_reset_i  => ctl_reset_i,
        ctl_stall_o  => i_sdram_busy,
        ctl_cyc_i    => ctl_cyc_i,
        ctl_we_i     => ctl_we_i,
        ctl_A_i      => i_sdram_addr,
        ctl_D_wr_i   => i_Din,
        ctl_D_rd_o   => i_sdram_dout,
        ctl_ack_o    => open
        );

    O_sdram_clk <= CLK_96_P;

    i_sdram_cyc  <= not(i_nCS) and i_A_stb;
    i_sdram_we   <= not i_nWE_long;

    -- SDRAM address is structured as:
    --   bits 22..21 are the bank (4 banks)
    --   bits 20..10 are the row (2048 rows)
    --   bits 9..2 are the column (256 cols)
    --   bits 1..0 are the byte offset (selecting 8 bits out of 32)
    -- A(9:0) is the BBC refresh address: feed this in as the row
    i_sdram_addr <= "000" & i_A(9 downto 0) & "0" & i_A(18 downto 10);

    -- ready once the controller has finished its start-up
    p_ready : process(CLK_48, rst_n)
    begin
        if rst_n = '0' then
            ready <= '0';
        elsif rising_edge(CLK_48) then
            if i_sdram_busy = '0' then
                ready <= '1';
            end if;
        end if;
    end process;

end rtl;
