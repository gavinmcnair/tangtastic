-- Inferred replacement for the Altera altsyncram wrapper "spram" of the MiSTer
-- Galaxian core (same entity, same ports).
-- SPDX-License-Identifier: GPL-3.0-only
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity spram is
	generic (
		 addr_width_g : integer := 8;
		 data_width_g : integer := 8
	);
	port (
		address : in  std_logic_vector(addr_width_g-1 downto 0);
		clken   : in  std_logic := '1';
		clock   : in  std_logic := '1';
		data    : in  std_logic_vector(data_width_g-1 downto 0);
		wren    : in  std_logic;
		q       : out std_logic_vector(data_width_g-1 downto 0)
	);
end spram;

architecture rtl of spram is
	type ram_t is array (0 to 2**addr_width_g-1) of std_logic_vector(data_width_g-1 downto 0);
	signal ram : ram_t;
begin
	process (clock)
	begin
		if rising_edge(clock) then
			if clken = '1' then
				if wren = '1' then
					ram(to_integer(unsigned(address))) <= data;
					q <= data;
				else
					q <= ram(to_integer(unsigned(address)));
				end if;
			end if;
		end if;
	end process;
end rtl;
