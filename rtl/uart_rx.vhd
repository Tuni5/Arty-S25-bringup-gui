-- UART receiver, 8N1. `valid` is high for one clock when `data` holds a new byte.
library ieee;
use ieee.std_logic_1164.all;

entity uart_rx is
  generic (G_CLKS_PER_BIT : positive := 868);
  port (
    clk   : in  std_logic;
    rx    : in  std_logic;
    data  : out std_logic_vector(7 downto 0);
    valid : out std_logic
  );
end entity;

architecture rtl of uart_rx is
  signal s0, s1 : std_logic := '1';
  signal sh     : std_logic_vector(7 downto 0) := (others => '0');
  signal cnt    : natural range 0 to G_CLKS_PER_BIT-1 := 0;
  signal bitn   : natural range 0 to 9 := 0;
  signal run    : std_logic := '0';
begin
  data <= sh;

  process (clk)
  begin
    if rising_edge(clk) then
      s0 <= rx;
      s1 <= s0;
      valid <= '0';
      if run = '0' then
        if s1 = '0' then                  -- start bit begins
          run  <= '1';
          cnt  <= G_CLKS_PER_BIT/2;       -- sample in the middle of each bit
          bitn <= 0;
        end if;
      elsif cnt = G_CLKS_PER_BIT-1 then
        cnt <= 0;
        if bitn = 0 then
          if s1 = '1' then run <= '0'; end if;   -- false start
          bitn <= 1;
        elsif bitn = 9 then
          run <= '0';
          if s1 = '1' then valid <= '1'; end if; -- stop bit ok
        else
          sh   <= s1 & sh(7 downto 1);
          bitn <= bitn + 1;
        end if;
      else
        cnt <= cnt + 1;
      end if;
    end if;
  end process;
end architecture;
