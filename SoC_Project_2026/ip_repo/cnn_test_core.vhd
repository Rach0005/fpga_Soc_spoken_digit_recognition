library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity cnn_test_core is
    port (
        clk         : in  std_logic;
        rstn        : in  std_logic;

        -- Chargement des 1220 entrees
        input_we    : in  std_logic;
        input_addr  : in  integer range 0 to 1219;
        input_data  : in  std_logic_vector(15 downto 0);

        -- Controle du calcul
        start       : in  std_logic;
        done        : out std_logic;

        -- Lecture des 12 resultats
        output_addr : in  integer range 0 to 11;
        output_data : out std_logic_vector(15 downto 0)
    );
end cnn_test_core;

architecture rtl of cnn_test_core is

    constant N_INPUT  : integer := 1220;
    constant N_OUTPUT : integer := 12;

    type input_mem_t is array (0 to N_INPUT-1)
        of std_logic_vector(15 downto 0);

    type output_mem_t is array (0 to N_OUTPUT-1)
        of unsigned(15 downto 0);

    signal input_mem : input_mem_t;

    signal output_mem : output_mem_t :=
        (others => (others => '0'));

    type state_t is (IDLE, COMPUTE);
    signal state : state_t := IDLE;

    signal input_cnt : integer range 0 to 1219 := 0;
    signal group_cnt : integer range 0 to 11 := 0;

begin

    -- Lecture du resultat demande
    output_data <= std_logic_vector(
        output_mem(output_addr)
    );

    -- Memoire d'entree
    process(clk)
    begin
        if rising_edge(clk) then
            if input_we = '1' then
                input_mem(input_addr) <= input_data;
            end if;
        end if;
    end process;

    -- Machine d'etats de calcul
    process(clk)
    begin
        if rising_edge(clk) then
            if rstn = '0' then

                state      <= IDLE;
                input_cnt  <= 0;
                group_cnt  <= 0;
                done       <= '0';
                output_mem <= (others => (others => '0'));

            else

                done <= '0';

                case state is

                    when IDLE =>

                        if start = '1' then

                            output_mem <=
                                (others => (others => '0'));

                            input_cnt <= 0;
                            group_cnt <= 0;
                            state     <= COMPUTE;

                        end if;

                    when COMPUTE =>

                        -- Addition modulo 2^16
                        output_mem(group_cnt) <=
                            output_mem(group_cnt)
                            + unsigned(input_mem(input_cnt));

                        -- Gestion du compteur de groupe
                        if group_cnt = N_OUTPUT-1 then
                            group_cnt <= 0;
                        else
                            group_cnt <= group_cnt + 1;
                        end if;

                        -- Gestion du compteur d'entree
                        if input_cnt = N_INPUT-1 then

                            done  <= '1';
                            state <= IDLE;

                        else
                            input_cnt <= input_cnt + 1;
                        end if;

                end case;
            end if;
        end if;
    end process;

end rtl;