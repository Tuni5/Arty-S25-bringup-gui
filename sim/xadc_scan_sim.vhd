-- Simulation stand-in for rtl/xadc_scan.vhd (no unisim library needed).
library ieee;
use ieee.std_logic_1164.all;

entity xadc_scan is
  port (
    clk   : in  std_logic;
    vauxp : in  std_logic_vector(5 downto 0);
    vauxn : in  std_logic_vector(5 downto 0);
    vals  : out std_logic_vector(119 downto 0)
  );
end entity;

architecture sim of xadc_scan is
begin
  --       temp   vccint vccaux vccbram a0     a1     a2     a3     a4     a5
  vals <= x"9E2" & x"553" & x"99B" & x"554" & x"4D2" & x"000" & x"FFF" & x"123" & x"456" & x"789";
end architecture;
