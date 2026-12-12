-- I2C master, one complete transaction per `start` pulse:
--   START, addr+W, wlen bytes [, repeated START, addr+R, rlen bytes], STOP
--   wlen = 0 and rlen > 0 : START, addr+R, rlen bytes, STOP
--   wlen = 0 and rlen = 0 : START, addr+W, STOP   (address probe)
-- Results, valid with `done`:
--   ack_ok  = '0' : address or a written byte was not acknowledged (no device)
--   bus_err = '1' : SDA stayed low even after nine recovery clocks
-- Clock stretching: the master waits as long as a slave holds SCL low. The
-- caller limits that time and ends a stalled transaction with `abort`, which
-- releases both lines and returns the master to idle.
library ieee;
use ieee.std_logic_1164.all;

entity i2c_xact is
  generic (G_DIV : positive := 250);   -- clk / G_DIV = 4 x SCL frequency
  port (
    clk     : in  std_logic;
    start   : in  std_logic;
    abort   : in  std_logic;
    addr    : in  std_logic_vector(6 downto 0);
    wlen    : in  natural range 0 to 3;
    wdata   : in  std_logic_vector(23 downto 0);   -- first byte in 23..16
    rlen    : in  natural range 0 to 5;
    busy    : out std_logic;
    done    : out std_logic;
    ack_ok  : out std_logic;
    bus_err : out std_logic;
    rdata   : out std_logic_vector(39 downto 0);   -- first byte in 39..32
    scl_low : out std_logic;                       -- '1' = pull SCL low
    sda_low : out std_logic;                       -- '1' = pull SDA low
    scl_i   : in  std_logic;
    sda_i   : in  std_logic
  );
end entity;

architecture rtl of i2c_xact is
  type st_t is (S_IDLE, S_CHK, S_CLR, S_STA0, S_STA1, S_STA2, S_STA3,
                S_BIT0, S_BIT1, S_BIT2, S_BIT3, S_STP0, S_STP1, S_STP2, S_STP3);
  signal st     : st_t := S_IDLE;
  signal div    : natural range 0 to G_DIV-1 := 0;
  signal tick   : std_logic := '0';
  signal a      : std_logic_vector(6 downto 0) := (others => '0');
  signal wl     : natural range 0 to 3 := 0;
  signal wd     : std_logic_vector(23 downto 0) := (others => '0');
  signal rl     : natural range 0 to 5 := 0;
  signal seg_rd : std_logic := '0';             -- '1' = read segment
  signal bidx   : natural range 0 to 5 := 0;    -- 0 = address byte
  signal bitn   : natural range 0 to 8 := 0;
  signal sh     : std_logic_vector(7 downto 0) := (others => '1');
  signal rsh    : std_logic_vector(7 downto 0) := (others => '0');
  signal ackbit : std_logic := '1';
  signal ok     : std_logic := '1';
  signal err    : std_logic := '0';
  signal clr    : natural range 0 to 9 := 0;
  signal rd     : std_logic_vector(39 downto 0) := (others => '0');
  signal scl_l, sda_l : std_logic := '0';
begin
  scl_low <= scl_l;
  sda_low <= sda_l;
  ack_ok  <= ok;
  bus_err <= err;
  rdata   <= rd;
  busy    <= '0' when st = S_IDLE else '1';

  process (clk)
    variable rx_byte : boolean;
  begin
    if rising_edge(clk) then
      done <= '0';
      tick <= '0';
      if div = G_DIV-1 then
        div  <= 0;
        tick <= '1';
      else
        div <= div + 1;
      end if;

      if abort = '1' then
        scl_l <= '0';
        sda_l <= '0';
        st    <= S_IDLE;

      elsif st = S_IDLE then
        scl_l <= '0';
        sda_l <= '0';
        if start = '1' then
          a   <= addr;
          wl  <= wlen;
          wd  <= wdata;
          rl  <= rlen;
          ok  <= '1';
          err <= '0';
          rd  <= (others => '0');
          if wlen = 0 and rlen /= 0 then seg_rd <= '1'; else seg_rd <= '0'; end if;
          bidx <= 0;
          clr  <= 0;
          div  <= 0;
          st   <= S_CHK;
        end if;

      -- advance on a tick; wait while a slave stretches the clock
      elsif tick = '1' and (scl_l = '1' or scl_i = '1') then
        rx_byte := (seg_rd = '1' and bidx /= 0);
        case st is
          -- bus free? otherwise clock a stuck slave out of its byte
          when S_CHK =>
            if sda_i = '1' then
              st <= S_STA0;
            elsif clr /= 9 then
              scl_l <= '1';
              st    <= S_CLR;
            else
              err  <= '1';                 -- SDA is stuck low
              ok   <= '0';
              done <= '1';
              st   <= S_IDLE;
            end if;
          when S_CLR =>
            scl_l <= '0';
            clr   <= clr + 1;
            st    <= S_CHK;

          -- (repeated) START
          when S_STA0 => sda_l <= '0'; st <= S_STA1;
          when S_STA1 => scl_l <= '0'; st <= S_STA2;
          when S_STA2 => sda_l <= '1'; st <= S_STA3;
          when S_STA3 =>
            scl_l <= '1';
            sh    <= a & seg_rd;
            bitn  <= 0;
            st    <= S_BIT0;

          -- one bit: SCL low / set SDA, SCL high, sample, SCL low
          when S_BIT0 =>
            if bitn /= 8 then
              sda_l <= not sh(7);
            elsif rx_byte and bidx /= rl then
              sda_l <= '1';                -- master ACK, more bytes follow
            else
              sda_l <= '0';                -- slave ACK slot, or master NACK
            end if;
            st <= S_BIT1;
          when S_BIT1 => scl_l <= '0'; st <= S_BIT2;
          when S_BIT2 =>
            if bitn /= 8 then
              rsh <= rsh(6 downto 0) & sda_i;
            else
              ackbit <= sda_i;
            end if;
            st <= S_BIT3;
          when S_BIT3 =>
            scl_l <= '1';
            if bitn /= 8 then
              bitn <= bitn + 1;
              sh   <= sh(6 downto 0) & '1';
              st   <= S_BIT0;
            else
              bitn <= 0;
              st   <= S_BIT0;
              if rx_byte then
                case bidx is
                  when 1      => rd(39 downto 32) <= rsh;
                  when 2      => rd(31 downto 24) <= rsh;
                  when 3      => rd(23 downto 16) <= rsh;
                  when 4      => rd(15 downto 8)  <= rsh;
                  when others => rd(7 downto 0)   <= rsh;
                end case;
                if bidx = rl then
                  st <= S_STP0;
                else
                  bidx <= bidx + 1;
                  sh   <= x"FF";
                end if;
              elsif ackbit = '1' then
                ok <= '0';                 -- not acknowledged
                st <= S_STP0;
              elsif seg_rd = '1' then      -- address of the read segment
                bidx <= 1;
                sh   <= x"FF";
              elsif bidx /= wl then        -- next byte to write
                bidx <= bidx + 1;
                case bidx is
                  when 0      => sh <= wd(23 downto 16);
                  when 1      => sh <= wd(15 downto 8);
                  when others => sh <= wd(7 downto 0);
                end case;
              elsif rl /= 0 then           -- switch to reading
                seg_rd <= '1';
                bidx   <= 0;
                st     <= S_STA0;
              else
                st <= S_STP0;
              end if;
            end if;

          -- STOP
          when S_STP0 => sda_l <= '1'; st <= S_STP1;
          when S_STP1 => scl_l <= '0'; st <= S_STP2;
          when S_STP2 => sda_l <= '0'; st <= S_STP3;
          when S_STP3 => done <= '1'; st <= S_IDLE;
          when others => st <= S_IDLE;
        end case;
      end if;
    end if;
  end process;
end architecture;
