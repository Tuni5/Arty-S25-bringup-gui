-- UART transmitter, 8N1.
-- Pulse `valid` for one clock while `busy` is low to send `data`.
library ieee;
use ieee.std_logic_1164.all;

entity uart_tx is
  generic (G_CLKS_PER_BIT : positive := 868);
  port (
    clk   : in  std_logic;
    data  : in  std_logic_vector(7 downto 0);
    valid : in  std_logic;
    busy  : out std_logic;
    tx    : out std_logic
  );
end entity;

architecture rtl of uart_tx is
  signal sh      : std_logic_vector(9 downto 0) := (others => '1');
  signal bits    : natural range 0 to 10 := 0;
  signal cnt     : natural range 0 to G_CLKS_PER_BIT-1 := 0;
begin
  busy <= '1' when bits /= 0 else '0';
  tx   <= sh(0);

  process (clk)
  begin
    if rising_edge(clk) then
      if bits = 0 then
        if valid = '1' then
          sh   <= '1' & data & '0';      -- stop, data (LSB first), start
          bits <= 10;
          cnt  <= 0;
        end if;
      elsif cnt = G_CLKS_PER_BIT-1 then
        cnt  <= 0;
        sh   <= '1' & sh(9 downto 1);
        bits <= bits - 1;
      else
        cnt <= cnt + 1;
      end if;
    end if;
  end process;
end architecture;
