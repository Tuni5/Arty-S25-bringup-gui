-- Behavioural I2C slave for the testbench. One entity, four personalities.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity i2c_slave_model is
  generic (
    G_ADDR : std_logic_vector(6 downto 0);
    G_KIND : string                            -- "TMP", "ADC", "DAC", "EE ", "MPU"
  );
  port (
    scl      : in    std_logic;
    sda      : inout std_logic;
    dac_code_in  : in  integer := 2048;        -- for the ADC model
    dac_code_out : out integer;                -- from the DAC model
    dac_ee       : out integer;
    tmp_raw  : in    integer := 3152           -- 24.625 C
  );
end entity;

architecture sim of i2c_slave_model is
  signal sda_low : boolean := false;
begin
  sda <= '0' when sda_low else 'Z';

  process (scl, sda, dac_code_in)
    type st_t is (IDLE, ADDR, WR, RD);
    variable st     : st_t := IDLE;
    variable bitn   : integer := 0;
    variable sh     : std_logic_vector(7 downto 0);
    variable me     : boolean := false;
    variable wcnt   : integer := 0;
    variable wb     : std_logic_vector(23 downto 0) := (others => '0');
    variable rcnt   : integer := 0;
    variable outb   : std_logic_vector(7 downto 0);
    variable ptr    : integer := 0;
    variable cfg    : std_logic_vector(15 downto 0) := x"8583";
    variable code   : integer := 2048;
    variable ee     : integer := 2048;
    variable mack   : std_logic;
    variable vdac, vddq : real;
    variable raw    : integer;
    variable awake  : boolean := false;        -- MPU6050 leaves sleep mode

    impure function rd_byte (n : integer) return std_logic_vector is
      variable w16 : std_logic_vector(15 downto 0);
      variable c12 : std_logic_vector(11 downto 0);
    begin
      if G_KIND = "MPU" then                   -- register = pointer + n
        case ptr + n is
          when 16#75# => return x"68";
          when 16#45# => if awake then return x"01"; else return x"00"; end if;
          when 16#46# => if awake then return x"23"; else return x"00"; end if;
          when others => return x"00";
        end case;
      end if;
      if G_KIND = "TMP" then
        w16 := std_logic_vector(to_signed(tmp_raw, 16));
      elsif G_KIND = "ADC" then
        vdac := real(dac_code_in) / 4096.0 * 3.3;
        vddq := 1.53477 - 0.31795 * vdac;
        case cfg(14 downto 12) is
          when "100"  => raw := integer(vddq / 62.5e-6);
          when "101"  => raw := integer(vdac / 125.0e-6);
          when "110"  => raw := integer(vddq / 2.0 / 62.5e-6);
          when others => raw := 0;
        end case;
        w16 := std_logic_vector(to_signed(raw, 16));
      else  -- DAC: status, code, eeprom
        c12 := std_logic_vector(to_unsigned(code, 12));
        case n is
          when 0 => return x"C0";
          when 1 => return c12(11 downto 4);
          when 2 => return c12(3 downto 0) & "0000";
          when 3 => c12 := std_logic_vector(to_unsigned(ee, 12));
                    return "0000" & c12(11 downto 8);
          when others => c12 := std_logic_vector(to_unsigned(ee, 12));
                    return c12(7 downto 0);
        end case;
      end if;
      if n mod 2 = 0 then return w16(15 downto 8); else return w16(7 downto 0); end if;
    end function;
  begin
    if G_KIND = "DAC" then dac_code_out <= code; dac_ee <= ee; end if;

    -- START / STOP
    if sda'event and to_x01(scl) = '1' then
      if to_x01(sda) = '0' then
        st := ADDR; bitn := 0; sda_low <= false;
      elsif to_x01(sda) = '1' then
        if st = WR and me then        -- commit a write
          if G_KIND = "MPU" and wcnt = 2 and wb(15 downto 0) = x"6B00" then
            awake := true;
          elsif G_KIND = "ADC" and wcnt = 3 and wb(23 downto 16) = x"01" then
            cfg := wb(15 downto 0);
          elsif G_KIND = "DAC" and wcnt = 2 then
            code := to_integer(unsigned(wb(11 downto 0)));
          elsif G_KIND = "DAC" and wcnt = 3 and wb(23 downto 21) = "011" then
            code := to_integer(unsigned(wb(15 downto 4)));
            ee   := code;
          end if;
          if G_KIND = "DAC" then dac_code_out <= code; dac_ee <= ee; end if;
        end if;
        st := IDLE; sda_low <= false;
      end if;

    elsif scl'event and to_x01(scl) = '1' then        -- rising: sample
      case st is
        when ADDR | WR =>
          if bitn < 8 then
            sh := sh(6 downto 0) & to_x01(sda);
            bitn := bitn + 1;
          end if;
        when RD =>
          if bitn = 9 then mack := to_x01(sda); end if;
        when others => null;
      end case;

    elsif scl'event and to_x01(scl) = '0' then        -- falling: drive
      case st is
        when ADDR =>
          if bitn = 8 then
            me := (sh(7 downto 1) = G_ADDR);
            sda_low <= me;
            bitn := 9;
          elsif bitn = 9 then
            sda_low <= false;
            bitn := 0;
            if not me then
              st := IDLE;
            elsif sh(0) = '1' then
              st := RD; rcnt := 0;
              outb := rd_byte(0);
              sda_low <= (outb(7) = '0');
              outb := outb(6 downto 0) & '1';
              bitn := 1;
            else
              st := WR; wcnt := 0;
            end if;
          end if;
        when WR =>
          if bitn = 8 then
            sda_low <= true;
            if wcnt < 3 then
              wb := wb(15 downto 0) & sh;
            end if;
            if wcnt = 0 then ptr := to_integer(unsigned(sh)); end if;
            wcnt := wcnt + 1;
            bitn := 9;
          elsif bitn = 9 then
            sda_low <= false;
            bitn := 0;
          end if;
        when RD =>
          if bitn < 8 then
            sda_low <= (outb(7) = '0');
            outb := outb(6 downto 0) & '1';
            bitn := bitn + 1;
          elsif bitn = 8 then
            sda_low <= false;        -- master ACK slot
            bitn := 9;
          else
            if mack = '0' then
              rcnt := rcnt + 1;
              outb := rd_byte(rcnt);
              sda_low <= (outb(7) = '0');
              outb := outb(6 downto 0) & '1';
              bitn := 1;
            else
              st := IDLE; sda_low <= false;
            end if;
          end if;
        when others => null;
      end case;
    end if;
  end process;
end architecture;
