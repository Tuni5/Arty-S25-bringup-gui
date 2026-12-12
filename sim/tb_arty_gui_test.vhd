-- Testbench: arty_gui_test with an optional MPU6050 model.
-- Prints every status line the board sends.
--   G_MPU   = false : no device on the bus
--   G_STUCK = true  : SCL is held low from outside (bus fault)
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.textio.all;

entity tb_arty_gui_test is
  generic (G_MPU : boolean := true; G_STUCK : boolean := false);
end entity;

architecture sim of tb_arty_gui_test is
  constant CPB : positive := 16;
  constant TCK : time := 10 ns;
  signal clk  : std_logic := '0';
  signal rx   : std_logic := '1';
  signal tx   : std_logic;
  signal scl, sda : std_logic;
  signal sw   : std_logic_vector(3 downto 0) := "0101";
  signal btn  : std_logic_vector(3 downto 0) := "0000";
  signal led  : std_logic_vector(3 downto 0);
  signal r0, g0, b0, r1, g1, b1 : std_logic;
  signal done : boolean := false;

  procedure send (signal r : out std_logic; s : string) is
    variable b : std_logic_vector(7 downto 0);
  begin
    for k in s'range loop
      b := std_logic_vector(to_unsigned(character'pos(s(k)), 8));
      r <= '0'; wait for CPB * TCK;
      for i in 0 to 7 loop r <= b(i); wait for CPB * TCK; end loop;
      r <= '1'; wait for CPB * TCK;
    end loop;
  end procedure;
begin
  clk <= not clk after TCK / 2 when not done else '0';
  scl <= '0' when G_STUCK else 'H';
  sda <= 'H';

  dut : entity work.arty_gui_test
    generic map (G_CLKS_PER_BIT => CPB, G_I2C_DIV => 8, G_I2C_PERIOD => 10_000,
                 G_I2C_TIMEOUT => 30_000, G_HUE_STEP => 20)
    port map (clk100 => clk, uart_rxd_out => tx, uart_txd_in => rx, sw => sw, btn => btn,
              led => led, led0_r => r0, led0_g => g0, led0_b => b0,
              led1_r => r1, led1_g => g1, led1_b => b1,
              ck_scl => scl, ck_sda => sda, vauxp => "000000", vauxn => "000000");

  -- MPU6050 model at 0x68: WHO_AM_I = 0x68, gyro Y = 0x0123 once it is awake
  gen_mpu : if G_MPU generate
    mpu_i : entity work.i2c_slave_model
      generic map (G_ADDR => "1101000", G_KIND => "MPU")
      port map (scl => scl, sda => sda, dac_code_out => open, dac_ee => open);
  end generate;

  process
    variable l : line;
    variable b : std_logic_vector(7 downto 0);
    variable c : character;
  begin
    wait until falling_edge(tx);
    wait for (CPB + CPB / 2) * TCK;
    for i in 0 to 7 loop b(i) := tx; wait for CPB * TCK; end loop;
    c := character'val(to_integer(unsigned(b)));
    if c = character'val(10) then
      writeline(output, l);
    elsif c /= character'val(13) then
      write(l, c);
    end if;
  end process;

  process
  begin
    wait for 1 ms;
    send(rx, "?");           wait for 200 us;   -- power-up state
    send(rx, "L5AFF8000?");  wait for 200 us;   -- LEDs 0101, RGB0 orange
    send(rx, "B00ff");                          -- unfinished command ...
    send(rx, "?");           wait for 200 us;   -- ... is dropped
    assert led = "0101" report "command L failed" severity failure;
    btn <= "0010"; wait for 60 us; btn <= "0000";   -- hold BTN1: colour wheel on RGB1
    send(rx, "?");           wait for 200 us;
    sw <= "1010";
    send(rx, "?");           wait for 200 us;
    report "testbench finished";
    done <= true;
    wait;
  end process;
end architecture;
