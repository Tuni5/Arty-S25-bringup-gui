-- Reads ten XADC channels in a loop: the on-chip sensors and the six analog
-- inputs A0..A5 of the shield header. Raw 12-bit codes:
--   temperature [C]        = code * 503.975 / 4096 - 273.15
--   VCCINT, VCCAUX, VCCBRAM [V] = code * 3 / 4096
--   A0..A5: voltage at the FPGA pin [V] = code / 4096 (0..1 V, unipolar);
--           the board divides the header voltage down to that range
library ieee;
use ieee.std_logic_1164.all;
library unisim;
use unisim.vcomponents.all;

entity xadc_scan is
  port (
    clk   : in  std_logic;                        -- 100 MHz
    vauxp : in  std_logic_vector(5 downto 0);     -- A0..A5
    vauxn : in  std_logic_vector(5 downto 0);
    -- 10 x 12 bit, first value in 119..108:
    -- temp, vccint, vccaux, vccbram, a0, a1, a2, a3, a4, a5
    vals  : out std_logic_vector(119 downto 0)
  );
end entity;

architecture rtl of xadc_scan is
  type addr_t is array (0 to 9) of std_logic_vector(6 downto 0);
  -- status registers: 0x00 temp, 0x01 VCCINT, 0x02 VCCAUX, 0x06 VCCBRAM,
  -- 0x10 + n = VAUXn.  A0..A5 = VAUX0, 1, 2, 10, 3, 4 (AMD package file)
  constant ADDR : addr_t := ("0000000", "0000001", "0000010", "0000110",
                             "0010000", "0010001", "0010010", "0011010",
                             "0010011", "0010100");
  signal daddr : std_logic_vector(6 downto 0);
  signal den   : std_logic := '0';
  signal drdy  : std_logic;
  signal do    : std_logic_vector(15 downto 0);
  signal ch    : natural range 0 to 9 := 0;
  signal pause : natural range 0 to 65535 := 0;
  signal waitr : std_logic := '0';
  signal v     : std_logic_vector(119 downto 0) := (others => '0');
  signal auxp, auxn : std_logic_vector(15 downto 0);
begin
  daddr <= ADDR(ch);
  vals  <= v;

  auxp <= "00000" & vauxp(3) & "00000" & vauxp(5) & vauxp(4) & vauxp(2) & vauxp(1) & vauxp(0);
  auxn <= "00000" & vauxn(3) & "00000" & vauxn(5) & vauxn(4) & vauxn(2) & vauxn(1) & vauxn(0);

  process (clk)
  begin
    if rising_edge(clk) then
      den <= '0';
      if waitr = '1' then
        if drdy = '1' then
          case ch is
            when 0      => v(119 downto 108) <= do(15 downto 4);
            when 1      => v(107 downto 96)  <= do(15 downto 4);
            when 2      => v(95 downto 84)   <= do(15 downto 4);
            when 3      => v(83 downto 72)   <= do(15 downto 4);
            when 4      => v(71 downto 60)   <= do(15 downto 4);
            when 5      => v(59 downto 48)   <= do(15 downto 4);
            when 6      => v(47 downto 36)   <= do(15 downto 4);
            when 7      => v(35 downto 24)   <= do(15 downto 4);
            when 8      => v(23 downto 12)   <= do(15 downto 4);
            when others => v(11 downto 0)    <= do(15 downto 4);
          end case;
          if ch = 9 then ch <= 0; else ch <= ch + 1; end if;
          waitr <= '0';
          pause <= 0;
        end if;
      elsif pause = 65535 then          -- one read every 0.66 ms
        den   <= '1';
        waitr <= '1';
      else
        pause <= pause + 1;
      end if;
    end if;
  end process;

  xadc_i : XADC
    generic map (
      INIT_40 => x"1000",               -- average 16 samples
      INIT_41 => x"2FFF",               -- continuous sequence, alarms off, calibration on
      INIT_42 => x"0400",               -- ADC clock = DCLK / 4 = 25 MHz
      INIT_48 => x"4701",               -- sequence: calibration, temp, VCCINT, VCCAUX, VCCBRAM
      INIT_49 => x"041F",               -- sequence: VAUX0, 1, 2, 3, 4, 10
      INIT_4A => x"4700",               -- averaging for the on-chip channels
      INIT_4B => x"041F",               -- averaging for the VAUX channels
      INIT_4C => x"0000",               -- unipolar
      INIT_4D => x"0000",
      INIT_4E => x"0000",
      INIT_4F => x"041F",               -- longer acquisition time for the VAUX channels
      SIM_DEVICE => "7SERIES"
    )
    port map (
      DCLK      => clk,
      DADDR     => daddr,
      DEN       => den,
      DWE       => '0',
      DI        => x"0000",
      DO        => do,
      DRDY      => drdy,
      RESET     => '0',
      CONVST    => '0',
      CONVSTCLK => '0',
      VP        => '0',
      VN        => '0',
      VAUXP     => auxp,
      VAUXN     => auxn,
      ALM       => open,
      OT        => open,
      BUSY      => open,
      CHANNEL   => open,
      EOC       => open,
      EOS       => open,
      JTAGBUSY     => open,
      JTAGLOCKED   => open,
      JTAGMODIFIED => open,
      MUXADDR      => open
    );
end architecture;
