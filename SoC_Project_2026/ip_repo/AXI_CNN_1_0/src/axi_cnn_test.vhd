library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity axi_cnn_test is
    port (
        aclk          : in std_logic;
        aresetn       : in std_logic;

        -- AXI Stream Slave : DMA vers CNN
        S_AXIS_TDATA  : in  std_logic_vector(15 downto 0);
        S_AXIS_TKEEP  : in  std_logic_vector(1 downto 0);
        S_AXIS_TVALID : in  std_logic;
        S_AXIS_TLAST  : in  std_logic;
        S_AXIS_TREADY : out std_logic;

        -- AXI Stream Master : CNN vers DMA
        M_AXIS_TDATA  : out std_logic_vector(15 downto 0);
        M_AXIS_TKEEP  : out std_logic_vector(1 downto 0);
        M_AXIS_TVALID : out std_logic;
        M_AXIS_TLAST  : out std_logic;
        M_AXIS_TREADY : in  std_logic
    );
end axi_cnn_test;


architecture rtl of axi_cnn_test is

    constant N_INPUT  : integer := 1220;
    constant N_OUTPUT : integer := 12;

    -------------------------------------------------------
    -- Declaration du CNN SystemVerilog
    -------------------------------------------------------

    component cnn_top is
        port (
            clk      : in  std_logic;
            rstn     : in  std_logic;
            start    : in  std_logic;
            busy     : out std_logic;
            done     : out std_logic;

            in_we    : in  std_logic;
            in_addr  : in  std_logic_vector(10 downto 0);
            in_data  : in  std_logic_vector(15 downto 0);

            out_addr : in  std_logic_vector(3 downto 0);
            out_data : out std_logic_vector(15 downto 0)
        );
    end component;

    -------------------------------------------------------
    -- Machine d'etats
    -------------------------------------------------------

    type state_t is (
        RECEIVE_DATA,
        START_CORE,
        WAIT_CORE,
        READ_ADDRESS,
        CAPTURE_DATA,
        SEND_DATA,
        ERROR_STATE
    );

    signal state : state_t := RECEIVE_DATA;

    signal rx_cnt : integer range 0 to N_INPUT-1 := 0;
    signal tx_cnt : integer range 0 to N_OUTPUT-1 := 0;

    -------------------------------------------------------
    -- Signaux internes du CNN
    -------------------------------------------------------

    signal core_start : std_logic;
    signal core_busy  : std_logic;
    signal core_done  : std_logic;

    signal input_we   : std_logic;

    signal input_addr : std_logic_vector(10 downto 0);
    signal output_addr : std_logic_vector(3 downto 0);

    signal core_output : std_logic_vector(15 downto 0);

    signal tx_data_reg : std_logic_vector(15 downto 0);

    signal axis_ready : std_logic;
    signal axis_valid : std_logic;

begin

    -------------------------------------------------------
    -- Interface AXI Slave
    -------------------------------------------------------

    axis_ready <= '1' when
        state = RECEIVE_DATA and aresetn = '1'
        else '0';

    S_AXIS_TREADY <= axis_ready;

    input_we <= '1' when
        axis_ready = '1' and
        S_AXIS_TVALID = '1' and
        S_AXIS_TKEEP = "11"
        else '0';

    input_addr <= std_logic_vector(
        to_unsigned(rx_cnt, 11)
    );

    -------------------------------------------------------
    -- Commande du CNN
    -------------------------------------------------------

    core_start <= '1' when
        state = START_CORE and aresetn = '1'
        else '0';

    output_addr <= std_logic_vector(
        to_unsigned(tx_cnt, 4)
    );

    -------------------------------------------------------
    -- Interface AXI Master
    -------------------------------------------------------

    axis_valid <= '1' when
        state = SEND_DATA and aresetn = '1'
        else '0';

    M_AXIS_TVALID <= axis_valid;

    M_AXIS_TDATA <= tx_data_reg;

    M_AXIS_TKEEP <= "11";

    M_AXIS_TLAST <= '1' when
        state = SEND_DATA and
        tx_cnt = N_OUTPUT-1 and
        aresetn = '1'
        else '0';

    -------------------------------------------------------
    -- Instanciation du veritable CNN
    -------------------------------------------------------

    U_CORE : cnn_top
        port map (
            clk      => aclk,
            rstn     => aresetn,

            start    => core_start,
            busy     => core_busy,
            done     => core_done,

            in_we    => input_we,
            in_addr  => input_addr,
            in_data  => S_AXIS_TDATA,

            out_addr => output_addr,
            out_data => core_output
        );

    -------------------------------------------------------
    -- FSM principale
    -------------------------------------------------------

    process(aclk)
    begin

        if rising_edge(aclk) then

            if aresetn = '0' then

                state       <= RECEIVE_DATA;
                rx_cnt      <= 0;
                tx_cnt      <= 0;
                tx_data_reg <= (others => '0');

            else

                case state is

                    ---------------------------------------
                    -- Reception des 1220 valeurs
                    ---------------------------------------

                    when RECEIVE_DATA =>

                        if axis_ready = '1' and
                           S_AXIS_TVALID = '1' then

                            if S_AXIS_TKEEP /= "11" then

                                state <= ERROR_STATE;

                            elsif rx_cnt = N_INPUT-1 then

                                if S_AXIS_TLAST = '1' then

                                    rx_cnt <= 0;
                                    state  <= START_CORE;

                                else

                                    state <= ERROR_STATE;

                                end if;

                            elsif S_AXIS_TLAST = '1' then

                                state <= ERROR_STATE;

                            else

                                rx_cnt <= rx_cnt + 1;

                            end if;

                        end if;

                    ---------------------------------------
                    -- Impulsion START pendant un cycle
                    ---------------------------------------

                    when START_CORE =>

                        state <= WAIT_CORE;

                    ---------------------------------------
                    -- Attente de la fin de l'inference
                    ---------------------------------------

                    when WAIT_CORE =>

                        if core_done = '1' then

                            tx_cnt <= 0;
                            state  <= READ_ADDRESS;

                        end if;

                    ---------------------------------------
                    -- Lecture synchrone de la RAM
                    ---------------------------------------

                    when READ_ADDRESS =>

                        state <= CAPTURE_DATA;

                    ---------------------------------------
                    -- Memorisation de la sortie CNN
                    ---------------------------------------

                    when CAPTURE_DATA =>

                        tx_data_reg <= core_output;
                        state       <= SEND_DATA;

                    ---------------------------------------
                    -- Envoi du resultat vers le DMA
                    ---------------------------------------

                    when SEND_DATA =>

                        if axis_valid = '1' and
                           M_AXIS_TREADY = '1' then

                            if tx_cnt = N_OUTPUT-1 then

                                tx_cnt <= 0;
                                rx_cnt <= 0;

                                state <= RECEIVE_DATA;

                            else

                                tx_cnt <= tx_cnt + 1;

                                state <= READ_ADDRESS;

                            end if;

                        end if;

                    ---------------------------------------
                    -- Erreur de protocole
                    ---------------------------------------

                    when ERROR_STATE =>

                        null;

                end case;

            end if;

        end if;

    end process;

end rtl;