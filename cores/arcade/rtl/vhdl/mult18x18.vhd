-- Inferred replacement for the Altera lpm_mult wrapper MULT18X18 of the MiSTer
-- Scramble core: signed 18 x 18 bit, no registers (a Gowin DSP block).
-- SPDX-License-Identifier: GPL-3.0-only
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity MULT18X18 is
	port (
		A : in  std_logic_vector(17 downto 0);
		B : in  std_logic_vector(17 downto 0);
		P : out std_logic_vector(35 downto 0)
	);
end MULT18X18;

architecture rtl of MULT18X18 is
begin
	P <= std_logic_vector(signed(A) * signed(B));
end rtl;
