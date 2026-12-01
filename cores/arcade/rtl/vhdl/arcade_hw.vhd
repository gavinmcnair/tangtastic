-- The two arcade boards of this core, as one VHDL entity: MikeJ's Konami
-- machine (patched: a Galaxian memory map) and its sound board (Frogger only).
-- Derived from scramble_top.vhd of Arcade-Scramble_MiSTer. Galaxian's discrete
-- sound is outside, in rtl/galaxian_sound.v.
-- SPDX-License-Identifier: GPL-3.0-only
library ieee;
use ieee.std_logic_1164.all;
use work.scramble_pack.all;

entity ARCADE_HW is
	port (
		I_GALAXIAN : in  std_logic;                     -- else Frogger

		O_VIDEO_R  : out std_logic_vector(7 downto 0);
		O_VIDEO_G  : out std_logic_vector(7 downto 0);
		O_VIDEO_B  : out std_logic_vector(7 downto 0);
		O_HSYNC    : out std_logic;
		O_VSYNC    : out std_logic;
		O_HBLANK   : out std_logic;
		O_VBLANK   : out std_logic;

		O_AUDIO    : out std_logic_vector(9 downto 0);  -- Frogger

		-- Frogger: the 8255 input ports (active low)
		I_PA       : in  std_logic_vector(7 downto 0);
		I_PB       : in  std_logic_vector(7 downto 0);
		I_PC       : in  std_logic_vector(7 downto 0);
		I_PD       : in  std_logic_vector(7 downto 0);
		-- Galaxian: ports at 6000, 6800, 7000 (active high)
		I_IN0      : in  std_logic_vector(7 downto 0);
		I_IN1      : in  std_logic_vector(7 downto 0);
		I_DSW      : in  std_logic_vector(7 downto 0);
		-- Galaxian: writes to the sound latches
		O_WR_6000  : out std_logic;
		O_WR_6800  : out std_logic;
		O_WR_7800  : out std_logic;
		O_ADDR     : out std_logic_vector(2 downto 0);
		O_DATA     : out std_logic_vector(7 downto 0);

		RESET      : in  std_logic;
		CLK        : in  std_logic;   -- four times the pixel rate
		ENA_12     : in  std_logic;
		ENA_6      : in  std_logic;
		ENA_6B     : in  std_logic;
		ENA_1_79   : in  std_logic;

		DL_ADDR    : in  std_logic_vector(15 downto 0);
		DL_WR      : in  std_logic;
		DL_DATA    : in  std_logic_vector(7 downto 0)
	);
end;

architecture RTL of ARCADE_HW is
	signal hwsel           : integer range 0 to 15;
	signal audio_addr      : std_logic_vector(15 downto 0);
	signal audio_data_out  : std_logic_vector(7 downto 0);
	signal audio_data_in   : std_logic_vector(7 downto 0);
	signal audio_data_oe_l : std_logic;
	signal main_data_oe_l  : std_logic;
	signal audio_rd_l      : std_logic;
	signal audio_wr_l      : std_logic;
	signal audio_iopc7     : std_logic;
	signal audio_reset_l   : std_logic;
	signal board_reset_l   : std_logic;
begin

	hwsel <= I_HWSEL_GALAXIAN when I_GALAXIAN = '1' else I_HWSEL_FROGGER;

	-- Galaxian has no sound board: it stays in reset and off the data bus
	board_reset_l  <= audio_reset_l and (not I_GALAXIAN);
	main_data_oe_l <= audio_data_oe_l or I_GALAXIAN;

	O_ADDR <= audio_addr(2 downto 0);
	O_DATA <= audio_data_out;

	u_scramble : entity work.SCRAMBLE
	port map (
		I_HWSEL          => hwsel,
		I_GALAXIAN_VIDEO => I_GALAXIAN,
		O_VIDEO_R        => O_VIDEO_R,
		O_VIDEO_G        => O_VIDEO_G,
		O_VIDEO_B        => O_VIDEO_B,
		O_HSYNC          => O_HSYNC,
		O_VSYNC          => O_VSYNC,
		O_HBLANK         => O_HBLANK,
		O_VBLANK         => O_VBLANK,
		O_ADDR           => audio_addr,
		O_DATA           => audio_data_out,
		I_DATA           => audio_data_in,
		I_DATA_OE_L      => main_data_oe_l,
		O_RD_L           => audio_rd_l,
		O_WR_L           => audio_wr_l,
		O_IOPC7          => audio_iopc7,
		O_RESET_WD_L     => audio_reset_l,
		I_IN0            => I_IN0,
		I_IN1            => I_IN1,
		I_DSW            => I_DSW,
		O_WR_6000        => O_WR_6000,
		O_WR_6800        => O_WR_6800,
		O_WR_7800        => O_WR_7800,
		ENA              => ENA_6,
		ENAB             => ENA_6B,
		ENA_12           => ENA_12,
		RESET            => RESET,
		CLK              => CLK,
		dl_addr          => DL_ADDR,
		dl_wr            => DL_WR,
		dl_data          => DL_DATA,
		PAUSE            => '0',
		hs_address       => (others => '0'),
		hs_data_out      => open,
		hs_data_in       => (others => '0'),
		hs_write         => '0',
		FlipVertical     => '0'
	);

	u_audio : entity work.SCRAMBLE_AUDIO
	port map (
		I_HWSEL        => hwsel,
		I_ADDR         => audio_addr,
		I_DATA         => audio_data_out,
		O_DATA         => audio_data_in,
		O_DATA_OE_L    => audio_data_oe_l,
		I_RD_L         => audio_rd_l,
		I_WR_L         => audio_wr_l,
		I_IOPC7        => audio_iopc7,
		O_AUDIO        => O_AUDIO,
		I_PA           => I_PA,
		I_PB           => I_PB,
		I_PC           => I_PC,
		I_PD           => I_PD,
		O_COIN_COUNTER => open,
		I_RESET_L      => board_reset_l,
		ENA            => ENA_6,
		ENA_1_79       => ENA_1_79,
		CLK            => CLK,
		dl_addr        => DL_ADDR,
		dl_wr          => DL_WR,
		dl_data        => DL_DATA
	);

end RTL;
