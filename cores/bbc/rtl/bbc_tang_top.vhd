-- BBC Micro Model B on a Tang Nano 20K, run by a MiSTle FPGA Companion
-- (Raspberry Pi Pico 2 W).
--
-- The machine is upstream BeebFpga's bbc_micro_core, unchanged. This top level
-- takes the place of upstream src/gowin/tang20k/src/bbc_micro_tang20k.vhd
-- (Dominic Beesley, David Banks, from work by Mike Stirling), from which the
-- core's port map, the clock structure and the HDMI serialisers come.
--
-- Differences from upstream's top level:
--   * all clocks come from the 27 MHz crystal (upstream needs the board's
--     MS5351 programmed for 135 MHz and 24.576 MHz);
--   * keyboard, joysticks, menu and storage come from the Companion (bbc_io);
--   * the ROMs come from flash at 0x600000 (upstream 0x500000);
--   * HDMI only, with the Companion's overlay (bbc_video). No SPDIF, I2S or
--     one bit audio: their pins are the Companion's. No VGA, external second
--     processor, analogue joystick converter or multiboot.

library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_unsigned.all;
use ieee.numeric_std.all;

entity bbc_tang_top is
    port (
        clk             : in    std_logic;                       -- 27 MHz

        -- Companion (Pico) SPI, the MiSTle "M0S" pins
        spi_csn         : in    std_logic;
        spi_sck         : in    std_logic;
        spi_mosi        : in    std_logic;
        spi_miso        : out   std_logic;
        spi_irqn        : out   std_logic;

        -- SD card
        sd_clk          : out   std_logic;
        sd_cmd          : inout std_logic;
        sd_dat          : inout std_logic_vector(3 downto 0);

        -- configuration flash
        mspi_cs         : out   std_logic;
        mspi_clk        : out   std_logic;
        mspi_di         : out   std_logic;
        mspi_do         : inout std_logic;
        mspi_hold       : out   std_logic;
        mspi_wp         : out   std_logic;

        -- board buttons, high when pressed
        btn_s1          : in    std_logic;
        btn_s2          : in    std_logic;
        leds_n          : out   std_logic_vector(5 downto 0);

        -- the on board amplifier is kept quiet (no frame clock)
        i2s_lrclk       : out   std_logic;
        ws2812_din      : out   std_logic;

        -- the Beeb's serial port on the USB serial lines
        uart_rx         : in    std_logic;
        uart_tx         : out   std_logic;

        -- a PS/2 keyboard here is ignored by the machine; the pins give the
        -- core's unused PS/2 logic somewhere to go
        ps2_clk         : inout std_logic;
        ps2_data        : inout std_logic;

        tmds_clk_p      : out   std_logic;
        tmds_clk_n      : out   std_logic;
        tmds_d_p        : out   std_logic_vector(2 downto 0);
        tmds_d_n        : out   std_logic_vector(2 downto 0);

        -- SDRAM inside the package
        O_sdram_clk     : out   std_logic;
        O_sdram_cke     : out   std_logic;
        O_sdram_cs_n    : out   std_logic;
        O_sdram_cas_n   : out   std_logic;
        O_sdram_ras_n   : out   std_logic;
        O_sdram_wen_n   : out   std_logic;
        IO_sdram_dq     : inout std_logic_vector(31 downto 0);
        O_sdram_addr    : out   std_logic_vector(10 downto 0);
        O_sdram_ba      : out   std_logic_vector(1 downto 0);
        O_sdram_dqm     : out   std_logic_vector(3 downto 0)
        );
end entity;

architecture rtl of bbc_tang_top is

    component rPLL
        generic (
            FCLKIN: in string := "100.0";
            DEVICE: in string := "GW1N-4";
            DYN_IDIV_SEL: in string := "false";
            IDIV_SEL: in integer := 0;
            DYN_FBDIV_SEL: in string := "false";
            FBDIV_SEL: in integer := 0;
            DYN_ODIV_SEL: in string := "false";
            ODIV_SEL: in integer := 8;
            PSDA_SEL: in string := "0000";
            DYN_DA_EN: in string := "false";
            DUTYDA_SEL: in string := "1000";
            CLKOUT_FT_DIR: in bit := '1';
            CLKOUTP_FT_DIR: in bit := '1';
            CLKOUT_DLY_STEP: in integer := 0;
            CLKOUTP_DLY_STEP: in integer := 0;
            CLKOUTD3_SRC: in string := "CLKOUT";
            CLKFB_SEL: in string := "internal";
            CLKOUT_BYPASS: in string := "false";
            CLKOUTP_BYPASS: in string := "false";
            CLKOUTD_BYPASS: in string := "false";
            CLKOUTD_SRC: in string := "CLKOUT";
            DYN_SDIV_SEL: in integer := 2
        );
        port (
            CLKOUT: out std_logic;
            LOCK: out std_logic;
            CLKOUTP: out std_logic;
            CLKOUTD: out std_logic;
            CLKOUTD3: out std_logic;
            RESET: in std_logic;
            RESET_P: in std_logic;
            CLKIN: in std_logic;
            CLKFB: in std_logic;
            FBDSEL: in std_logic_vector(5 downto 0);
            IDSEL: in std_logic_vector(5 downto 0);
            ODSEL: in std_logic_vector(5 downto 0);
            PSDA: in std_logic_vector(3 downto 0);
            DUTYDA: in std_logic_vector(3 downto 0);
            FDLY: in std_logic_vector(3 downto 0)
        );
    end component;

    component CLKDIV
        generic (
            DIV_MODE : string := "2";
            GSREN: in string := "false"
        );
        port (
            CLKOUT: out std_logic;
            HCLKIN: in std_logic;
            RESETN: in std_logic;
            CALIB: in std_logic
        );
    end component;

    component OSER10
        generic (
            GSREN : string := "false";
            LSREN : string := "true"
        );
        port (
            Q : out std_logic;
            D0 : in std_logic;
            D1 : in std_logic;
            D2 : in std_logic;
            D3 : in std_logic;
            D4 : in std_logic;
            D5 : in std_logic;
            D6 : in std_logic;
            D7 : in std_logic;
            D8 : in std_logic;
            D9 : in std_logic;
            FCLK : in std_logic;
            PCLK : in std_logic;
            RESET : in std_logic
        );
    end component;

    component ELVDS_OBUF
        port (
            I : in std_logic;
            O : out std_logic;
            OB : out std_logic
        );
    end component;

    -- Verilog: rtl/bbc_io.v
    component bbc_io
        port (
            clk             : in    std_logic;
            por             : in    std_logic;
            spi_csn         : in    std_logic;
            spi_sck         : in    std_logic;
            spi_mosi        : in    std_logic;
            spi_miso        : out   std_logic;
            spi_irqn        : out   std_logic;
            buttons         : in    std_logic_vector(1 downto 0);
            sd_clk          : out   std_logic;
            sd_cmd          : inout std_logic;
            sd_dat          : inout std_logic_vector(3 downto 0);
            flash_cs_n      : out   std_logic;
            flash_sck       : out   std_logic;
            flash_mosi      : out   std_logic;
            flash_miso      : inout std_logic;
            flash_hold_n    : out   std_logic;
            flash_wp_n      : out   std_logic;
            mem_ready       : in    std_logic;
            rom_busy        : out   std_logic;
            rom_addr        : out   std_logic_vector(18 downto 0);
            rom_data        : out   std_logic_vector(7 downto 0);
            rom_stb         : out   std_logic;
            rom_we_n        : out   std_logic;
            sdram_refresh   : out   std_logic;
            powerup_reset_n : out   std_logic;
            hard_reset_n    : out   std_logic;
            kbd_clken_1mhz  : in    std_logic;
            kbd_autoscan_n  : in    std_logic;
            kbd_pa          : in    std_logic_vector(6 downto 0);
            kbd_pa7         : out   std_logic;
            kbd_ca2         : out   std_logic;
            kbd_rst_n       : out   std_logic;
            beeb_sd_ss_n    : in    std_logic;
            beeb_sd_sck     : in    std_logic;
            beeb_sd_mosi    : in    std_logic;
            beeb_sd_miso    : out   std_logic;
            joystick1       : out   std_logic_vector(4 downto 0);
            joystick2       : out   std_logic_vector(4 downto 0);
            analog_js1      : out   std_logic;
            analog_js2      : out   std_logic;
            adc_ch0         : out   std_logic_vector(11 downto 0);
            adc_ch1         : out   std_logic_vector(11 downto 0);
            adc_ch2         : out   std_logic_vector(11 downto 0);
            adc_ch3         : out   std_logic_vector(11 downto 0);
            fire1_n         : out   std_logic;
            fire2_n         : out   std_logic;
            copro           : out   std_logic;
            volume          : out   std_logic_vector(9 downto 0);
            sound           : out   std_logic_vector(2 downto 0);
            caps_led        : in    std_logic;
            shift_led       : in    std_logic;
            osd_strobe      : out   std_logic;
            osd_start       : out   std_logic;
            osd_data        : out   std_logic_vector(7 downto 0);
            osd_enabled     : in    std_logic;
            video_mode      : out   std_logic_vector(1 downto 0);
            video_status    : out   std_logic_vector(1 downto 0);
            leds_n          : out   std_logic_vector(5 downto 0)
        );
    end component;

    -- Verilog: rtl/bbc_video.v
    component bbc_video
        port (
            clk_sys         : in    std_logic;
            reset           : in    std_logic;
            data_in_strobe  : in    std_logic;
            data_in_start   : in    std_logic;
            data_in         : in    std_logic_vector(7 downto 0);
            osd_enabled     : out   std_logic;
            mode            : in    std_logic_vector(1 downto 0);
            status          : in    std_logic_vector(1 downto 0);
            clk             : in    std_logic;
            core_r          : in    std_logic_vector(3 downto 0);
            core_g          : in    std_logic_vector(3 downto 0);
            core_b          : in    std_logic_vector(3 downto 0);
            core_hs         : in    std_logic;
            core_vs         : in    std_logic;
            core_mhz12      : in    std_logic;
            r               : out   std_logic_vector(7 downto 0);
            g               : out   std_logic_vector(7 downto 0);
            b               : out   std_logic_vector(7 downto 0);
            blank           : out   std_logic;
            hsync           : out   std_logic;
            vsync           : out   std_logic;
            aspect_169      : out   std_logic;
            audio_enable    : out   std_logic
        );
    end component;

    signal clock_27        : std_logic;
    signal clock_48        : std_logic;
    signal clock_96        : std_logic;
    signal clock_96_p      : std_logic;
    signal clock_135       : std_logic;
    signal lock_96         : std_logic;
    signal lock_135        : std_logic;
    signal por             : std_logic;

    signal powerup_reset_n : std_logic;
    signal hard_reset_n    : std_logic;
    signal mem_ready       : std_logic;
    signal sdram_refresh   : std_logic;
    signal rom_busy        : std_logic;
    signal rom_addr        : std_logic_vector(18 downto 0);
    signal rom_data        : std_logic_vector(7 downto 0);
    signal rom_stb         : std_logic;
    signal rom_we_n        : std_logic;

    signal ext_A_stb       : std_logic;
    signal ext_A           : std_logic_vector (18 downto 0);
    signal ext_Din         : std_logic_vector (7 downto 0);
    signal ext_Dout        : std_logic_vector (7 downto 0);
    signal ext_nCS         : std_logic;
    signal ext_nWE         : std_logic;
    signal ext_nWE_long    : std_logic;
    signal ext_nOE         : std_logic;

    signal kbd_1mhz        : std_logic;
    signal kbd_autoscan_n  : std_logic;
    signal kbd_pa          : std_logic_vector(6 downto 0);
    signal kbd_pa7         : std_logic;
    signal kbd_ca2         : std_logic;
    signal kbd_rst_n       : std_logic;
    signal caps_led        : std_logic;
    signal shift_led       : std_logic;

    signal beeb_sd_ss_n    : std_logic;
    signal beeb_sd_sck     : std_logic;
    signal beeb_sd_mosi    : std_logic;
    signal beeb_sd_miso    : std_logic;

    signal joystick1       : std_logic_vector(4 downto 0);
    signal joystick2       : std_logic_vector(4 downto 0);
    signal analog_js1      : std_logic;
    signal analog_js2      : std_logic;
    signal adc_ch0         : std_logic_vector(11 downto 0);
    signal adc_ch1         : std_logic_vector(11 downto 0);
    signal adc_ch2         : std_logic_vector(11 downto 0);
    signal adc_ch3         : std_logic_vector(11 downto 0);
    signal fire1_n         : std_logic;
    signal fire2_n         : std_logic;

    signal copro_mode      : std_logic;
    signal volume          : std_logic_vector(9 downto 0);
    signal audio_l         : std_logic_vector(19 downto 0);
    signal audio_r         : std_logic_vector(19 downto 0);
    signal sound_setting   : std_logic_vector(2 downto 0);
    signal psg_strobe      : std_logic;
    signal psg_regs        : std_logic_vector(78 downto 0);
    signal chip_mute       : std_logic;
    signal pcm_l           : std_logic_vector(15 downto 0);
    signal pcm_r           : std_logic_vector(15 downto 0);

    -- the F12 setting "Sound" (rtl/bbc_sound_out.v)
    component bbc_sound_out
        port (
            clk             : in    std_logic;
            setting         : in    std_logic_vector(2 downto 0);
            psg_strobe      : in    std_logic;
            psg_regs        : in    std_logic_vector(78 downto 0);
            volume          : in    std_logic_vector(9 downto 0);
            core_l          : in    std_logic_vector(15 downto 0);
            core_r          : in    std_logic_vector(15 downto 0);
            chip_mute       : out   std_logic;
            out_l           : out   std_logic_vector(15 downto 0);
            out_r           : out   std_logic_vector(15 downto 0)
            );
    end component;

    signal vga_red         : std_logic_vector(3 downto 0);
    signal vga_green       : std_logic_vector(3 downto 0);
    signal vga_blue        : std_logic_vector(3 downto 0);
    signal vga_hsync       : std_logic;
    signal vga_vsync       : std_logic;
    signal video_mhz12     : std_logic;

    signal osd_strobe      : std_logic;
    signal osd_start       : std_logic;
    signal osd_data        : std_logic_vector(7 downto 0);
    signal osd_enabled     : std_logic;
    signal video_mode      : std_logic_vector(1 downto 0);
    signal video_status    : std_logic_vector(1 downto 0);

    signal hdmi_r          : std_logic_vector(7 downto 0);
    signal hdmi_g          : std_logic_vector(7 downto 0);
    signal hdmi_b          : std_logic_vector(7 downto 0);
    signal hdmi_blank      : std_logic;
    signal hdmi_hsync      : std_logic;
    signal hdmi_vsync      : std_logic;
    signal hdmi_aspect_169 : std_logic;
    signal hdmi_audio_en   : std_logic;

    signal tmds_r          : std_logic_vector(9 downto 0);
    signal tmds_g          : std_logic_vector(9 downto 0);
    signal tmds_b          : std_logic_vector(9 downto 0);

    signal video_reset     : std_logic;

begin

    i2s_lrclk  <= '0';
    ws2812_din <= '0';

    --------------------------------------------------------
    -- Clocks
    --------------------------------------------------------

    -- 27 MHz * 32 / 9 = 96 MHz (SDRAM), a copy 180 degrees later for its clock
    -- pin, and 48 MHz (the machine)
    pll_sys : rPLL
        generic map (
            FCLKIN => "27",
            DEVICE => "GW2AR-18C",
            IDIV_SEL => 8,
            FBDIV_SEL => 31,
            ODIV_SEL => 8,
            DYN_SDIV_SEL => 2,
            PSDA_SEL => "1000"
        )
        port map (
            CLKIN    => clk,
            CLKOUT   => clock_96,
            CLKOUTP  => clock_96_p,
            CLKOUTD  => clock_48,
            CLKOUTD3 => open,
            LOCK     => lock_96,
            RESET    => '0',
            RESET_P  => '0',
            CLKFB    => '0',
            FBDSEL   => (others => '0'),
            IDSEL    => (others => '0'),
            ODSEL    => (others => '0'),
            PSDA     => (others => '0'),
            DUTYDA   => (others => '0'),
            FDLY     => (others => '0')
            );

    -- 27 MHz * 5 = 135 MHz (HDMI bits), / 5 = the 27 MHz pixel clock
    pll_hdmi : rPLL
        generic map (
            FCLKIN => "27",
            DEVICE => "GW2AR-18C",
            IDIV_SEL => 0,
            FBDIV_SEL => 4,
            ODIV_SEL => 4
        )
        port map (
            CLKIN    => clk,
            CLKOUT   => clock_135,
            CLKOUTP  => open,
            CLKOUTD  => open,
            CLKOUTD3 => open,
            LOCK     => lock_135,
            RESET    => '0',
            RESET_P  => '0',
            CLKFB    => '0',
            FBDSEL   => (others => '0'),
            IDSEL    => (others => '0'),
            ODSEL    => (others => '0'),
            PSDA     => (others => '0'),
            DUTYDA   => (others => '0'),
            FDLY     => (others => '0')
            );

    clkdiv5 : CLKDIV
        generic map (
            DIV_MODE => "5",
            GSREN => "false"
        )
        port map (
            RESETN => lock_135,
            HCLKIN => clock_135,
            CLKOUT => clock_27,
            CALIB  => '0'
        );

    por <= not (lock_96 and lock_135);
    video_reset <= not powerup_reset_n;

    --------------------------------------------------------
    -- Companion, keyboard, joysticks, storage, ROMs, resets
    --------------------------------------------------------

    io : bbc_io
        port map (
            clk             => clock_48,
            por             => por,
            spi_csn         => spi_csn,
            spi_sck         => spi_sck,
            spi_mosi        => spi_mosi,
            spi_miso        => spi_miso,
            spi_irqn        => spi_irqn,
            buttons(0)      => btn_s1,
            buttons(1)      => btn_s2,
            sd_clk          => sd_clk,
            sd_cmd          => sd_cmd,
            sd_dat          => sd_dat,
            flash_cs_n      => mspi_cs,
            flash_sck       => mspi_clk,
            flash_mosi      => mspi_di,
            flash_miso      => mspi_do,
            flash_hold_n    => mspi_hold,
            flash_wp_n      => mspi_wp,
            mem_ready       => mem_ready,
            rom_busy        => rom_busy,
            rom_addr        => rom_addr,
            rom_data        => rom_data,
            rom_stb         => rom_stb,
            rom_we_n        => rom_we_n,
            sdram_refresh   => sdram_refresh,
            powerup_reset_n => powerup_reset_n,
            hard_reset_n    => hard_reset_n,
            kbd_clken_1mhz  => kbd_1mhz,
            kbd_autoscan_n  => kbd_autoscan_n,
            kbd_pa          => kbd_pa,
            kbd_pa7         => kbd_pa7,
            kbd_ca2         => kbd_ca2,
            kbd_rst_n       => kbd_rst_n,
            beeb_sd_ss_n    => beeb_sd_ss_n,
            beeb_sd_sck     => beeb_sd_sck,
            beeb_sd_mosi    => beeb_sd_mosi,
            beeb_sd_miso    => beeb_sd_miso,
            joystick1       => joystick1,
            joystick2       => joystick2,
            analog_js1      => analog_js1,
            analog_js2      => analog_js2,
            adc_ch0         => adc_ch0,
            adc_ch1         => adc_ch1,
            adc_ch2         => adc_ch2,
            adc_ch3         => adc_ch3,
            fire1_n         => fire1_n,
            fire2_n         => fire2_n,
            copro           => copro_mode,
            volume          => volume,
            sound           => sound_setting,
            caps_led        => caps_led,
            shift_led       => shift_led,
            osd_strobe      => osd_strobe,
            osd_start       => osd_start,
            osd_data        => osd_data,
            osd_enabled     => osd_enabled,
            video_mode      => video_mode,
            video_status    => video_status,
            leds_n          => leds_n
        );

    --------------------------------------------------------
    -- BBC Micro Core (upstream, unchanged)
    --------------------------------------------------------

    bbc_micro : entity work.bbc_micro_core
        generic map (
            IncludeAMXMouse        => false,
            IncludeSPISD           => true,
            IncludeSID             => true,
            IncludeMusic5000       => true,
            IncludeMusic5000Filter => true,
            IncludeMusic5000SPDIF  => false,
            IncludeMixerResampler  => true,
            IncludeSpeech          => true,
            IncludeICEDebugger     => false,
            IncludeCoPro6502       => true,
            IncludeCoProSPI        => false,
            IncludeCoProExt        => false,
            IncludeVideoNuLA       => true,
            IncludeTrace           => false,
            IncludeSRGB            => false,
            IncludeVGA             => true,   -- the picture, see bbc_video
            IncludeHDMI            => false,
            IncludeSerial          => true,
            UseOrigKeyboard        => true,   -- the keyboard, see bbc_keyboard
            UseT65Core             => true,
            UseAlanDCore           => false
        )
        port map (
            clock_27        => clock_27,
            clock_48        => clock_48,
            clock_avr       => clock_48,
            hard_reset_n    => hard_reset_n,
            powerup_reset_n => powerup_reset_n,
            ps2_kbd_clk     => ps2_clk,
            ps2_kbd_data    => ps2_data,
            ps2_mse_clk     => open,
            ps2_mse_data    => open,

            vga_red         => vga_red,
            vga_green       => vga_green,
            vga_blue        => vga_blue,
            vga_hsync       => vga_hsync,
            vga_vsync       => vga_vsync,
            video_mhz12     => video_mhz12,

            audio_l         => open,
            audio_r         => open,
            audio_src       => '1',
            volume          => unsigned(volume),
            hd_audio_l      => audio_l,
            hd_audio_r      => audio_r,
            psg_audio       => open,
            psg_strobe      => psg_strobe,
            psg_regs        => psg_regs,
            psg_mute        => chip_mute,
            sid_audio       => open,
            sid_strobe      => open,
            m5k_filter_en   => '1',
            m5k_audio_l     => open,
            m5k_audio_r     => open,
            m5k_strobe      => open,
            m5k_spdif       => open,
            ext_nOE         => ext_nOE,
            ext_nWE         => ext_nWE,
            ext_nWE_long    => ext_nWE_long,
            ext_nCS         => ext_nCS,
            ext_A           => ext_A,
            ext_A_stb       => ext_A_stb,
            ext_Dout        => ext_Dout,
            ext_Din         => ext_Din,
            SDMISO          => beeb_sd_miso,
            SDSS            => beeb_sd_ss_n,
            SDCLK           => beeb_sd_sck,
            SDMOSI          => beeb_sd_mosi,
            caps_led        => caps_led,
            shift_led       => shift_led,
            keyb_dip        => "00000000",
            ext_keyb_led1   => open,
            ext_keyb_led2   => open,
            ext_keyb_led3   => open,
            ext_keyb_1mhz   => kbd_1mhz,
            ext_keyb_en_n   => kbd_autoscan_n,
            ext_keyb_pa     => kbd_pa,
            ext_keyb_rst_n  => kbd_rst_n,
            ext_keyb_ca2    => kbd_ca2,
            ext_keyb_pa7    => kbd_pa7,
            rtc_mgmt_we     => '0',
            rtc_mgmt_addr   => (others => '0'),
            rtc_mgmt_din    => (others => '0'),
            rtc_mgmt_dout   => open,
            config_key      => '0',
            config          => open,
            joystick1       => joystick1,
            joystick2       => joystick2,
            analog_js1      => analog_js1,
            analog_js2      => analog_js2,
            adc_ch0         => adc_ch0,
            adc_ch1         => adc_ch1,
            adc_ch2         => adc_ch2,
            adc_ch3         => adc_ch3,
            fire1_n         => fire1_n,
            fire2_n         => fire2_n,
            lpstb_n         => '1',
            avr_reset       => '1',
            avr_RxD         => '1',
            avr_TxD         => open,
            serial_RxD      => uart_rx,
            serial_TxD      => uart_tx,
            cpu_addr        => open,
            m128_mode       => '0',
            copro_mode      => copro_mode,
            copro_ext       => '0',
            p_spi_ssel      => '0',
            p_spi_sck       => '0',
            p_spi_mosi      => '0',
            p_spi_miso      => open,
            p_irq_b         => open,
            p_nmi_b         => open,
            p_rst_b         => open,
            ext_tube_r_nw   => open,
            ext_tube_nrst   => open,
            ext_tube_ntube  => open,
            ext_tube_phi2   => open,
            ext_tube_a      => open,
            ext_tube_di     => open,
            ext_tube_do     => x"FE",
            ext_1mhz_clken  => open,
            ext_1mhz_nrst   => open,
            ext_1mhz_pgfc_n => open,
            ext_1mhz_pgfd_n => open,
            ext_1mhz_r_nw   => open,
            ext_1mhz_addr   => open,
            ext_1mhz_di     => open,
            ext_1mhz_do     => (others => '1'),
            ext_1mhz_irq_n  => '1',
            ext_1mhz_nmi_n  => '1',
            hdmi_aspect     => "00",
            hdmi_audio_en   => '0',
            vid_debug       => '0',
            tmds_r          => open,
            tmds_g          => open,
            tmds_b          => open,
            trace_data      => open,
            trace_r_nw      => open,
            trace_sync      => open,
            trace_rstn      => open,
            trace_phi2      => open,
            test            => open
        );

    --------------------------------------------------------
    -- SDRAM
    --------------------------------------------------------

    mem : entity work.bbc_mem
        port map (
            CLK_96         => clock_96,
            CLK_96_P       => clock_96_p,
            CLK_48         => clock_48,
            rst_n          => powerup_reset_n,
            ready          => mem_ready,
            refresh        => sdram_refresh,
            core_A_stb     => ext_A_stb,
            core_A         => ext_A,
            core_Din       => ext_Din,
            core_Dout      => ext_Dout,
            core_nCS       => ext_nCS,
            core_nWE_long  => ext_nWE_long,
            core_nOE       => ext_nOE,
            rom_busy       => rom_busy,
            rom_addr       => rom_addr,
            rom_data       => rom_data,
            rom_stb        => rom_stb,
            rom_we_n       => rom_we_n,
            O_sdram_clk    => O_sdram_clk,
            O_sdram_cke    => O_sdram_cke,
            O_sdram_cs_n   => O_sdram_cs_n,
            O_sdram_cas_n  => O_sdram_cas_n,
            O_sdram_ras_n  => O_sdram_ras_n,
            O_sdram_wen_n  => O_sdram_wen_n,
            IO_sdram_dq    => IO_sdram_dq,
            O_sdram_addr   => O_sdram_addr,
            O_sdram_ba     => O_sdram_ba,
            O_sdram_dqm    => O_sdram_dqm
        );

    --------------------------------------------------------
    -- Video and sound
    --------------------------------------------------------

    video : bbc_video
        port map (
            clk_sys        => clock_48,
            reset          => video_reset,
            data_in_strobe => osd_strobe,
            data_in_start  => osd_start,
            data_in        => osd_data,
            osd_enabled    => osd_enabled,
            mode           => video_mode,
            status         => video_status,
            clk            => clock_27,
            core_r         => vga_red,
            core_g         => vga_green,
            core_b         => vga_blue,
            core_hs        => vga_hsync,
            core_vs        => vga_vsync,
            core_mhz12     => video_mhz12,
            r              => hdmi_r,
            g              => hdmi_g,
            b              => hdmi_b,
            blank          => hdmi_blank,
            hsync          => hdmi_hsync,
            vsync          => hdmi_vsync,
            aspect_169     => hdmi_aspect_169,
            audio_enable   => hdmi_audio_en
        );

    -- Original: the core's output.  Clean ... Bass: the chip made anew
    -- (rtl/bbc_sound.v), speech, SID and Music 5000 from the core.
    sound_out : bbc_sound_out
        port map (
            clk            => clock_48,
            setting        => sound_setting,
            psg_strobe     => psg_strobe,
            psg_regs       => psg_regs,
            volume         => volume,
            core_l         => audio_l(19 downto 4),
            core_r         => audio_r(19 downto 4),
            chip_mute      => chip_mute,
            out_l          => pcm_l,
            out_r          => pcm_r
            );

    inst_hdmi : entity work.hdmi
        generic map (
            FREQ => 27000000,   -- pixel clock
            FS   => 48000,
            CTS  => 27000,
            N    => 6144
            )
        port map (
            I_CLK_PIXEL    => clock_27,
            I_R            => hdmi_r,
            I_G            => hdmi_g,
            I_B            => hdmi_b,
            I_BLANK        => hdmi_blank,
            I_HSYNC        => hdmi_hsync,
            I_VSYNC        => hdmi_vsync,
            I_ASPECT_169   => hdmi_aspect_169,
            I_AUDIO_ENABLE => hdmi_audio_en,
            I_AUDIO_PCM_L  => pcm_l,
            I_AUDIO_PCM_R  => pcm_r,
            O_RED          => tmds_r,
            O_GREEN        => tmds_g,
            O_BLUE         => tmds_b
            );

    serialisers : block
        signal serialized_c : std_logic;
        signal serialized_r : std_logic;
        signal serialized_g : std_logic;
        signal serialized_b : std_logic;
    begin
        ser_b : OSER10
            generic map (GSREN => "false", LSREN => "true")
            port map(
                PCLK => clock_27, FCLK => clock_135, RESET => por, Q => serialized_b,
                D0 => tmds_b(0), D1 => tmds_b(1), D2 => tmds_b(2), D3 => tmds_b(3), D4 => tmds_b(4),
                D5 => tmds_b(5), D6 => tmds_b(6), D7 => tmds_b(7), D8 => tmds_b(8), D9 => tmds_b(9));

        ser_g : OSER10
            generic map (GSREN => "false", LSREN => "true")
            port map(
                PCLK => clock_27, FCLK => clock_135, RESET => por, Q => serialized_g,
                D0 => tmds_g(0), D1 => tmds_g(1), D2 => tmds_g(2), D3 => tmds_g(3), D4 => tmds_g(4),
                D5 => tmds_g(5), D6 => tmds_g(6), D7 => tmds_g(7), D8 => tmds_g(8), D9 => tmds_g(9));

        ser_r : OSER10
            generic map (GSREN => "false", LSREN => "true")
            port map(
                PCLK => clock_27, FCLK => clock_135, RESET => por, Q => serialized_r,
                D0 => tmds_r(0), D1 => tmds_r(1), D2 => tmds_r(2), D3 => tmds_r(3), D4 => tmds_r(4),
                D5 => tmds_r(5), D6 => tmds_r(6), D7 => tmds_r(7), D8 => tmds_r(8), D9 => tmds_r(9));

        ser_c : OSER10
            generic map (GSREN => "false", LSREN => "true")
            port map(
                PCLK => clock_27, FCLK => clock_135, RESET => por, Q => serialized_c,
                D0 => '1', D1 => '1', D2 => '1', D3 => '1', D4 => '1',
                D5 => '0', D6 => '0', D7 => '0', D8 => '0', D9 => '0');

        obuf_c : ELVDS_OBUF port map (I => serialized_c, O => tmds_clk_p,  OB => tmds_clk_n);
        obuf_b : ELVDS_OBUF port map (I => serialized_b, O => tmds_d_p(0), OB => tmds_d_n(0));
        obuf_g : ELVDS_OBUF port map (I => serialized_g, O => tmds_d_p(1), OB => tmds_d_n(1));
        obuf_r : ELVDS_OBUF port map (I => serialized_r, O => tmds_d_p(2), OB => tmds_d_n(2));
    end block;

end architecture;
