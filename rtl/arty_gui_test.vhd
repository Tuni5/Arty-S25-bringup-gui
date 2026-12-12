-- Arty S7-25: GUI test in plain VHDL (no CPU).
--
-- The PC polls the board over UART (115200 8N1). The board answers each '?'
-- with one status line and executes simple commands.
--
-- PC -> board
--   ?          send the status line
--   L<h>       set the four LEDs LD2..LD5, one hex digit (bit 0 = LD2)
--   A<rrggbb>  set RGB LED 0 (LD0) to a colour, six hex digits
--   B<rrggbb>  set RGB LED 1 (LD1)
--
-- board -> PC, all fields hexadecimal:
--   $<sw><btn><led> <rgb0> <rgb1> <temp> <vccint> <vccaux> <vccbram>
--    <a0> <a1> <a2> <a3> <a4> <a5> <i2c> <addr> <who> <gyro> <gsum> <gcnt> CR LF
--   sw, btn, led   one digit each (bit 0 = SW0 / BTN0 / LD2)
--   rgb0, rgb1     six digits, the colour the LED shows now
--   temp .. a5     three digits each, raw XADC codes (see xadc_scan.vhd)
--   i2c            0 = no device answered, 1 = MPU6050 answered,
--                  2 = bus fault (timeout or SDA stuck), bus was reset
--   addr           I2C address that answered (68 or 69), 00 if none
--   who            content of register WHO_AM_I (0x75), 00 if none
--   gyro           four digits, signed: last gyro Y reading (131 steps per deg/s)
--   gsum           eight digits, signed: running sum of all gyro Y readings
--   gcnt           four digits: running count of gyro Y readings (one every 10 ms)
--                  The PC forms differences of gsum and gcnt between two status
--                  lines, so the rotation angle does not depend on its poll rate.
--
-- Buttons: while BTN0 is held, RGB LED 0 runs through the colour wheel and
-- keeps the colour when released. BTN1 does the same for RGB LED 1.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity arty_gui_test is
  generic (
    G_CLKS_PER_BIT : positive := 868;          -- 100 MHz / 115200 baud
    G_I2C_DIV      : positive := 250;          -- 100 MHz / 250 / 4 = 100 kHz SCL
    G_I2C_PERIOD   : positive := 1_000_000;    -- read the MPU6050 every 10 ms
    G_I2C_TIMEOUT  : positive := 15_000_000;   -- 150 ms, then reset the bus
    G_HUE_STEP     : positive := 260_000       -- colour wheel: 1536 steps in 4 s
  );
  port (
    clk100       : in    std_logic;
    uart_rxd_out : out   std_logic;             -- board -> PC
    uart_txd_in  : in    std_logic;             -- PC -> board
    sw           : in    std_logic_vector(3 downto 0);
    btn          : in    std_logic_vector(3 downto 0);
    led          : out   std_logic_vector(3 downto 0);
    led0_r, led0_g, led0_b : out std_logic;
    led1_r, led1_g, led1_b : out std_logic;
    ck_scl       : inout std_logic;
    ck_sda       : inout std_logic;
    vauxp        : in    std_logic_vector(5 downto 0);   -- A0..A5
    vauxn        : in    std_logic_vector(5 downto 0)
  );
end entity;

architecture rtl of arty_gui_test is

  constant A_MPU0  : std_logic_vector(6 downto 0) := "1101000";   -- 0x68, AD0 low
  constant A_MPU1  : std_logic_vector(6 downto 0) := "1101001";   -- 0x69, AD0 high
  constant REG_WHO  : std_logic_vector(7 downto 0) := x"75";   -- WHO_AM_I
  constant REG_PWR  : std_logic_vector(7 downto 0) := x"6B";   -- PWR_MGMT_1, 0x00 = awake
  constant REG_GYRY : std_logic_vector(7 downto 0) := x"45";   -- GYRO_YOUT_H, _L follows

  ---------------------------------------------------------------------------
  -- status line: a character with bit 7 set inserts hex digit number (code - 128)
  ---------------------------------------------------------------------------
  constant NNIB : natural := 66;
  type nib_t is array (0 to NNIB-1) of std_logic_vector(3 downto 0);

  function tpl return string is
    variable s : string(1 to 100);
    variable n : natural := 0;       -- characters written
    variable k : natural := 0;       -- next hex digit
    procedure lit (c : character) is
    begin
      n := n + 1; s(n) := c;
    end procedure;
    procedure hex (cnt : natural) is
    begin
      for i in 1 to cnt loop
        n := n + 1; s(n) := character'val(128 + k); k := k + 1;
      end loop;
    end procedure;
  begin
    lit('$'); hex(3);                       -- sw, btn, led
    lit(' '); hex(6);                       -- rgb0
    lit(' '); hex(6);                       -- rgb1
    for i in 1 to 10 loop
      lit(' '); hex(3);                     -- ten XADC values
    end loop;
    lit(' '); hex(1);                       -- i2c status
    lit(' '); hex(2);                       -- address
    lit(' '); hex(2);                       -- WHO_AM_I
    lit(' '); hex(4);                       -- gyro Y
    lit(' '); hex(8);                       -- sum of gyro Y
    lit(' '); hex(4);                       -- count of gyro Y readings
    lit(character'val(13)); lit(character'val(10));
    return s(1 to n);
  end function;

  type rom_t is array (natural range <>) of std_logic_vector(7 downto 0);
  function to_rom (s : string) return rom_t is
    variable r : rom_t(0 to s'length-1);
  begin
    for i in s'range loop
      r(i - s'low) := std_logic_vector(to_unsigned(character'pos(s(i)), 8));
    end loop;
    return r;
  end function;
  constant ROM : rom_t := to_rom(tpl);

  function hexchar (n : std_logic_vector(3 downto 0)) return std_logic_vector is
    variable v : natural := to_integer(unsigned(n));
  begin
    if v < 10 then
      return std_logic_vector(to_unsigned(48 + v, 8));      -- '0'..'9'
    end if;
    return std_logic_vector(to_unsigned(55 + v, 8));        -- 'A'..'F'
  end function;

  -- value of a hex character, 16 if it is none
  function hexval (c : std_logic_vector(7 downto 0)) return natural is
    variable v : natural := to_integer(unsigned(c));
  begin
    if v >= 48 and v <= 57  then return v - 48; end if;
    if v >= 65 and v <= 70  then return v - 55; end if;
    if v >= 97 and v <= 102 then return v - 87; end if;
    return 16;
  end function;

  -- position on the colour wheel (0..1535) -> red & green & blue
  function wheel (h : natural range 0 to 1535) return std_logic_vector is
    variable x  : unsigned(7 downto 0) := to_unsigned(h mod 256, 8);
    variable nx : unsigned(7 downto 0) := not x;
    constant FF : unsigned(7 downto 0) := x"FF";
    constant Z  : unsigned(7 downto 0) := x"00";
  begin
    case h / 256 is
      when 0      => return std_logic_vector(FF & x  & Z);    -- red -> yellow
      when 1      => return std_logic_vector(nx & FF & Z);    -- yellow -> green
      when 2      => return std_logic_vector(Z  & FF & x);    -- green -> cyan
      when 3      => return std_logic_vector(Z  & nx & FF);   -- cyan -> blue
      when 4      => return std_logic_vector(x  & Z  & FF);   -- blue -> magenta
      when others => return std_logic_vector(FF & Z  & nx);   -- magenta -> red
    end case;
  end function;

  ---------------------------------------------------------------------------
  signal clk : std_logic;

  -- UART
  signal tx_data  : std_logic_vector(7 downto 0) := (others => '0');
  signal tx_valid : std_logic := '0';
  signal tx_busy  : std_logic;
  signal rx_data  : std_logic_vector(7 downto 0);
  signal rx_valid : std_logic;

  -- inputs
  signal sw_s0, sw_s1   : std_logic_vector(3 downto 0) := (others => '0');
  signal btn_s0, btn_s1 : std_logic_vector(3 downto 0) := (others => '0');

  -- outputs
  signal led_r  : std_logic_vector(3 downto 0) := (others => '0');
  signal rgb0, rgb1 : std_logic_vector(23 downto 0) := (others => '0');
  signal hue0, hue1 : natural range 0 to 1535 := 0;
  signal hcnt   : natural range 0 to G_HUE_STEP-1 := 0;
  signal pwm    : unsigned(9 downto 0) := (others => '0');

  -- command parser
  signal cmd    : std_logic_vector(7 downto 0) := (others => '0');
  signal need   : natural range 0 to 6 := 0;
  signal arg    : std_logic_vector(23 downto 0) := (others => '0');
  signal req    : std_logic := '0';

  -- XADC
  signal xvals  : std_logic_vector(119 downto 0);

  -- I2C
  type ist_t is (I_WAIT, I_GO, I_BUSY);
  signal ist      : ist_t := I_WAIT;
  signal iper     : natural range 0 to G_I2C_PERIOD-1 := 0;
  signal iwd      : natural range 0 to G_I2C_TIMEOUT-1 := 0;
  signal second   : std_logic := '0';         -- '1' = trying 0x69
  signal phase    : natural range 0 to 2 := 0; -- 0 WHO_AM_I, 1 wake up, 2 gyro Y
  signal awake    : std_logic := '0';
  signal x_wlen   : natural range 0 to 3 := 1;
  signal x_wdata  : std_logic_vector(23 downto 0) := (others => '0');
  signal x_rlen   : natural range 0 to 5 := 1;
  signal gyro     : std_logic_vector(15 downto 0) := (others => '0');
  signal gsum     : signed(31 downto 0) := (others => '0');
  signal gcnt     : unsigned(15 downto 0) := (others => '0');
  signal x_start  : std_logic := '0';
  signal x_abort  : std_logic := '0';
  signal x_addr   : std_logic_vector(6 downto 0) := A_MPU0;
  signal x_done, x_ack, x_err : std_logic;
  signal x_rdata  : std_logic_vector(39 downto 0);
  signal scl_low, sda_low : std_logic;
  signal scl_s0, scl_s1, sda_s0, sda_s1 : std_logic := '1';
  signal i2c_stat : std_logic_vector(3 downto 0) := x"0";
  signal i2c_addr : std_logic_vector(7 downto 0) := x"00";
  signal i2c_who  : std_logic_vector(7 downto 0) := x"00";

  -- status line
  type tst_t is (T_IDLE, T_CHAR, T_SEND, T_WAIT);
  signal tst  : tst_t := T_IDLE;
  signal snap : nib_t := (others => x"0");
  signal tpos : natural range 0 to ROM'length := 0;

begin

  clk <= clk100;

  -- open-drain I2C pins
  ck_scl <= '0' when scl_low = '1' else 'Z';
  ck_sda <= '0' when sda_low = '1' else 'Z';

  uart_tx_i : entity work.uart_tx
    generic map (G_CLKS_PER_BIT => G_CLKS_PER_BIT)
    port map (clk => clk, data => tx_data, valid => tx_valid, busy => tx_busy,
              tx => uart_rxd_out);

  uart_rx_i : entity work.uart_rx
    generic map (G_CLKS_PER_BIT => G_CLKS_PER_BIT)
    port map (clk => clk, rx => uart_txd_in, data => rx_data, valid => rx_valid);

  i2c_i : entity work.i2c_xact
    generic map (G_DIV => G_I2C_DIV)
    port map (clk => clk, start => x_start, abort => x_abort, addr => x_addr,
              wlen => x_wlen, wdata => x_wdata,
              rlen => x_rlen, busy => open, done => x_done, ack_ok => x_ack,
              bus_err => x_err, rdata => x_rdata, scl_low => scl_low,
              sda_low => sda_low, scl_i => scl_s1, sda_i => sda_s1);

  xadc_i : entity work.xadc_scan
    port map (clk => clk, vauxp => vauxp, vauxn => vauxn, vals => xvals);

  ---------------------------------------------------------------------------
  -- commands from the PC, buttons, LEDs
  ---------------------------------------------------------------------------
  process (clk)
    variable hv : natural range 0 to 16;
    variable a  : std_logic_vector(23 downto 0);
  begin
    if rising_edge(clk) then
      sw_s0  <= sw;   sw_s1  <= sw_s0;
      btn_s0 <= btn;  btn_s1 <= btn_s0;
      pwm    <= pwm + 1;

      -- colour wheel while a button is held
      if hcnt = G_HUE_STEP-1 then
        hcnt <= 0;
        if btn_s1(0) = '1' then
          if hue0 = 1535 then hue0 <= 0; else hue0 <= hue0 + 1; end if;
          rgb0 <= wheel(hue0);
        end if;
        if btn_s1(1) = '1' then
          if hue1 = 1535 then hue1 <= 0; else hue1 <= hue1 + 1; end if;
          rgb1 <= wheel(hue1);
        end if;
      else
        hcnt <= hcnt + 1;
      end if;

      -- command parser: command letter, then `need` hex digits
      if tst /= T_IDLE then
        req <= '0';
      end if;
      if rx_valid = '1' then
        hv := hexval(rx_data);
        if need /= 0 and hv /= 16 then
          a   := arg(19 downto 0) & std_logic_vector(to_unsigned(hv, 4));
          arg <= a;
          if need = 1 then
            case cmd is
              when x"4C"  => led_r <= a(3 downto 0);     -- 'L'
              when x"41"  => rgb0  <= a;                 -- 'A'
              when others => rgb1  <= a;                 -- 'B'
            end case;
          end if;
          need <= need - 1;
        else
          -- a new command; an unfinished one is dropped
          need <= 0;
          cmd  <= rx_data;
          case rx_data is
            when x"3F"         => req  <= '1';           -- '?'
            when x"4C"         => need <= 1;             -- 'L'
            when x"41" | x"42" => need <= 6;             -- 'A', 'B'
            when others        => null;
          end case;
        end if;
      end if;
    end if;
  end process;

  led <= led_r;

  -- RGB LEDs: 8-bit colour on a 10-bit ramp, so full scale is 25 % duty
  led0_r <= '1' when pwm < unsigned(rgb0(23 downto 16)) else '0';
  led0_g <= '1' when pwm < unsigned(rgb0(15 downto 8))  else '0';
  led0_b <= '1' when pwm < unsigned(rgb0(7 downto 0))   else '0';
  led1_r <= '1' when pwm < unsigned(rgb1(23 downto 16)) else '0';
  led1_g <= '1' when pwm < unsigned(rgb1(15 downto 8))  else '0';
  led1_b <= '1' when pwm < unsigned(rgb1(7 downto 0))   else '0';

  ---------------------------------------------------------------------------
  -- MPU6050, every G_I2C_PERIOD: read WHO_AM_I at 0x68, else at 0x69. If the
  -- device answers, wake it up once (it powers up asleep), then read gyro Y
  -- and add the reading to a running sum. No device is a normal result. A transaction that does not finish within
  -- G_I2C_TIMEOUT is aborted, which resets the bus master.
  ---------------------------------------------------------------------------
  process (clk)
  begin
    if rising_edge(clk) then
      x_start <= '0';
      x_abort <= '0';

      if ck_scl = '0' then scl_s0 <= '0'; else scl_s0 <= '1'; end if;
      if ck_sda = '0' then sda_s0 <= '0'; else sda_s0 <= '1'; end if;
      scl_s1 <= scl_s0;
      sda_s1 <= sda_s0;

      if iper /= G_I2C_PERIOD-1 then
        iper <= iper + 1;
      end if;

      case ist is
        when I_WAIT =>
          if iper = G_I2C_PERIOD-1 then
            iper    <= 0;
            second  <= '0';
            phase   <= 0;
            x_addr  <= A_MPU0;
            x_wlen  <= 1;
            x_wdata <= REG_WHO & x"0000";
            x_rlen  <= 1;
            ist     <= I_GO;
          end if;

        when I_GO =>
          x_start <= '1';
          iwd     <= 0;
          ist     <= I_BUSY;

        when I_BUSY =>
          if x_done = '1' then
            ist <= I_WAIT;
            if x_err = '1' then
              i2c_stat <= x"2"; i2c_addr <= x"00"; i2c_who <= x"00";
              awake    <= '0';
            elsif phase = 0 then
              if x_ack = '1' then
                i2c_stat <= x"1";
                i2c_addr <= '0' & x_addr;
                i2c_who  <= x_rdata(39 downto 32);
                if awake = '0' then
                  phase   <= 1;                 -- PWR_MGMT_1 := 0x00
                  x_wlen  <= 2;
                  x_wdata <= REG_PWR & x"0000";
                  x_rlen  <= 0;
                else
                  phase   <= 2;
                  x_wlen  <= 1;
                  x_wdata <= REG_GYRY & x"0000";
                  x_rlen  <= 2;
                end if;
                ist <= I_GO;
              elsif second = '0' then
                second <= '1';
                x_addr <= A_MPU1;
                ist    <= I_GO;
              else
                i2c_stat <= x"0"; i2c_addr <= x"00"; i2c_who <= x"00";
                awake    <= '0';
              end if;
            elsif phase = 1 then
              awake   <= x_ack;
              phase   <= 2;
              x_wlen  <= 1;
              x_wdata <= REG_GYRY & x"0000";
              x_rlen  <= 2;
              ist     <= I_GO;
            elsif x_ack = '1' then              -- phase 2: gyro Y, high byte first
              gyro <= x_rdata(39 downto 24);
              gsum <= gsum + resize(signed(x_rdata(39 downto 24)), 32);
              gcnt <= gcnt + 1;
            end if;
          elsif iwd = G_I2C_TIMEOUT-1 then
            x_abort  <= '1';
            i2c_stat <= x"2"; i2c_addr <= x"00"; i2c_who <= x"00";
            awake    <= '0';
            ist      <= I_WAIT;
          else
            iwd <= iwd + 1;
          end if;
      end case;
    end if;
  end process;

  ---------------------------------------------------------------------------
  -- status line
  ---------------------------------------------------------------------------
  process (clk)
    variable c : std_logic_vector(7 downto 0);
  begin
    if rising_edge(clk) then
      tx_valid <= '0';
      case tst is
        when T_IDLE =>
          if req = '1' then
            -- take all values at one instant
            snap(0) <= sw_s1;
            snap(1) <= btn_s1;
            snap(2) <= led_r;
            for i in 0 to 5 loop
              snap(3 + i) <= rgb0(23 - 4*i downto 20 - 4*i);
              snap(9 + i) <= rgb1(23 - 4*i downto 20 - 4*i);
            end loop;
            for i in 0 to 29 loop
              snap(15 + i) <= xvals(119 - 4*i downto 116 - 4*i);
            end loop;
            snap(45) <= i2c_stat;
            snap(46) <= i2c_addr(7 downto 4);
            snap(47) <= i2c_addr(3 downto 0);
            snap(48) <= i2c_who(7 downto 4);
            snap(49) <= i2c_who(3 downto 0);
            for i in 0 to 3 loop
              snap(50 + i) <= gyro(15 - 4*i downto 12 - 4*i);
              snap(62 + i) <= std_logic_vector(gcnt(15 - 4*i downto 12 - 4*i));
            end loop;
            for i in 0 to 7 loop
              snap(54 + i) <= std_logic_vector(gsum(31 - 4*i downto 28 - 4*i));
            end loop;
            tpos <= 0;
            tst  <= T_CHAR;
          end if;

        when T_CHAR =>
          if tpos = ROM'length then
            tst <= T_IDLE;
          else
            c := ROM(tpos);
            if c(7) = '1' then
              tx_data <= hexchar(snap(to_integer(unsigned(c(6 downto 0)))));
            else
              tx_data <= c;
            end if;
            tst <= T_SEND;
          end if;

        when T_SEND =>
          if tx_busy = '0' then
            tx_valid <= '1';
            tpos     <= tpos + 1;
            tst      <= T_WAIT;
          end if;

        when T_WAIT =>
          tst <= T_CHAR;
      end case;
    end if;
  end process;

end architecture;
