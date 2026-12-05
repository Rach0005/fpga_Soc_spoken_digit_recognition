`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 26.11.2026 19:49:32
// Design Name: 
// Module Name: cnn_layer
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module cnn_layer #(
    parameter int IS_CONV = 1,
    parameter int IN_H    = 61,
    parameter int IN_W    = 20,
    parameter int IN_C    = 1,
    parameter int OUT_H   = 30,          
    parameter int OUT_W   = 10,          
    parameter int OUT_C   = 16,
    parameter int RELU    = 1,          
    parameter int POOL    = 1,
    parameter int SHIFT   = 15,          
    parameter int ACT_W   = 16,
    parameter int W_W     = 8,
    parameter int B_W     = 32,
    parameter int ACC_W   = 48,
    parameter     W_FILE  = "weights_L0.mem",
    parameter     B_FILE  = "bias_L0.mem",
    // calculés
    parameter int N_IN    = IN_H * IN_W * IN_C,
    parameter int N_OUT   = OUT_H * OUT_W * OUT_C,
    parameter int W_DEPTH = IS_CONV ? OUT_C * 9 * IN_C : OUT_C * N_IN,
    parameter int IN_AW   = (N_IN    > 1) ? $clog2(N_IN)    : 1,
    parameter int OUT_AW  = (N_OUT   > 1) ? $clog2(N_OUT)   : 1,
    parameter int W_AW    = (W_DEPTH > 1) ? $clog2(W_DEPTH) : 1
)(
    input  logic               clk,
    input  logic               rstn,
    input  logic               start,
    input  logic signed [ACT_W-1:0] in_data,     // entre de calcul lue à partir de la RAM
    output logic               done,        // impulsion : couche terminée

    output logic [IN_AW-1:0]   in_addr,     // adresse du pixel lu à ce cycle
    //output logic [W_AW-1:0]    w_addr,      // adresse du poids (debug en 3a, interne en 3b)
    //output logic               in_bounds,   // debug : 1 = pixel dans l'image, 0 = padding
    //output logic               mac_valid,   // debug : 1 = un MAC est émis à ce cycle

    output logic               out_we,      // écriture d'un résultat
    output logic [OUT_AW-1:0]  out_addr, 
    
    output logic signed [ACT_W-1:0] out_data
);

    localparam int NSUB = (IS_CONV && POOL) ? 4 : 1;   // sous-positions de pooling
    
    //logic signed [W_W-1 : 0] w_rom [0: W_DEPTH-1];
    (* rom_style = "block" *)
    logic signed [W_W-1:0] w_rom [0:W_DEPTH-1];
    initial begin
        $readmemh(W_FILE, w_rom);
    end
    
    logic signed [B_W-1 : 0] b_rom [0: OUT_C-1];
    initial begin
        $readmemh(B_FILE, b_rom);
    end
    
    always_ff @(posedge clk) begin
        w_data    <= w_rom[w_addr];
        bias_data <= b_rom[oc];
    end
    
    
    
    typedef enum logic [2:0] {
        S_IDLE,
        S_RUN,
        S_DRAIN,
        S_POST,
        S_WRITE
    } state_t;
    state_t state;
       

    localparam int OC_W = (OUT_C > 1) ? $clog2(OUT_C) : 1;
    localparam int PH_W = (OUT_H > 1) ? $clog2(OUT_H) : 1;
    localparam int PW_W = (OUT_W > 1) ? $clog2(OUT_W) : 1;
    localparam int IC_W = (IN_C  > 1) ? $clog2(IN_C)  : 1;
    localparam int K_W  = (N_IN  > 1) ? $clog2(N_IN)  : 1;
    
    logic [OC_W-1:0] oc;
    logic [PH_W-1:0] ph;
    logic [PW_W-1:0] pw;
    
    logic [1:0] sub;
    logic [1:0] ky;
    logic [1:0] kx;
    
    logic [IC_W-1:0] ic;
    logic [K_W-1:0]  k;
       
    localparam int POOL_FACTOR = (IS_CONV && POOL) ? 2 : 1;

    localparam int IH_W = $clog2(POOL_FACTOR * OUT_H + 2) + 1;
    localparam int IW_W = $clog2(POOL_FACTOR * OUT_W + 2) + 1;
    
    logic signed [IH_W-1:0] oh, ih;
    logic signed [IW_W-1:0] ow, iw;
    logic last_mac;
    logic in_bounds;
    logic mac_valid;
    
    //signaux lecture ROM des weights
    logic [W_AW-1:0]    w_addr; 
    
    // signaux de calcul 
    logic signed  [W_W-1 : 0] w_data;
    logic signed  [B_W-1 : 0] bias_data; 
    logic signed  [ACC_W-1:0] bias_ext;
    logic signed [ACT_W-1:0] x_eff; 
    logic signed [ACC_W-1:0] acc;
    logic signed [ACT_W-1:0] y;
    
    
    // signal qui memorise le max pour le pooling
    logic signed [ACT_W-1:0] best;
    
    logic first_mac;
    // sigaux de control calcul retardes
    logic s1_valid;
    logic s1_mask;
    logic s1_first;
    
    
    assign bias_ext = ACC_W'( bias_data );
    
    always_comb begin
        oh = (IS_CONV && POOL)? 2*ph + (sub >> 1) : ph;
        ow = (IS_CONV && POOL)? 2*pw + (sub & 1) : pw;
        ih = oh + ky -1;
        iw = ow + kx -1;
        if (IS_CONV) begin 
            in_bounds = (ih >= 0) && (ih < IN_H) && (iw >= 0) && (iw < IN_W);
            in_addr = in_bounds? IN_AW'((ih*IN_W + iw)*IN_C + ic) : '0;
            w_addr = W_AW'(((oc *3 + ky)*3 + kx)*IN_C + ic);
            out_addr = OUT_AW'((ph*OUT_W + pw) * OUT_C + oc);
            last_mac = (ky == 2)&&(kx == 2)&&(ic == IN_C -1);
            first_mac = (ky == 0)&&(kx == 0)&&(ic == 0);
            x_eff = s1_mask? in_data : '0;
       end else begin 
            in_bounds = 1'b1;
            in_addr = IN_AW'(k);
            w_addr  = W_AW'(oc*N_IN + k);
            out_addr = OUT_AW'(oc);
            last_mac = (k == N_IN - 1);
            first_mac = (k == 0);
            x_eff = in_data;
      end 
   end
   
   assign mac_valid = (state == S_RUN);
   assign out_we = (state == S_WRITE);
   
   always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
        state <= S_IDLE;
        done <= 1'b0;
        oc <= 0; ph <= 0; pw <= 0; sub <= 0;
        ky <= 0; kx <= 0; ic <= 0; k <= 0;
        s1_valid <= 0;
        s1_mask <= 0;
        s1_first <= 0;
    end else begin
        done <= 1'b0;
        s1_valid <= mac_valid;
        s1_first <= first_mac;
        s1_mask <= in_bounds;  
        unique case (state) 
            S_IDLE : begin
                if (start) begin 
                    oc <= 0; ph <= 0; pw <= 0; sub <= 0;
                    ky <= 0; kx <= 0; ic <= 0; k <= 0;
                    state <= S_RUN;
                end 
            end 
            
            S_RUN :  begin
                if(last_mac) begin
                    ky <= 0; kx <= 0; ic <= 0; k<= 0;
                    state <= S_DRAIN;
                end else if (IS_CONV) begin 
                    if (ic != IN_C - 1) begin
                        ic <= ic + 1;
                    end else begin 
                        ic <= 0 ;
                        if (kx != 2) begin 
                            kx <= kx + 1;
                        end else begin 
                            kx <= 0;
                            ky <= ky + 1;
                       end  
                    end
                end  else begin 
                    k <= k + 1;
                end 
            end
            
            S_DRAIN:  state <= S_POST;
            
            S_POST: begin 
                if ( sub != NSUB -1 ) begin 
                    sub <= sub + 1;
                    state <= S_RUN; 
                end else begin
                    sub <= 0;
                    state <= S_WRITE;
                end 
                if (!sub) begin 
                    best <= y;                               //(premier des 4 : on le prend)
                end else begin 
                    if (y > best) begin  best <= y; end      //(on garde le plus grand)
                end 
            end
            
            S_WRITE :  begin 
                 if (pw != OUT_W - 1) begin 
                    pw <= pw + 1;
                    state <= S_RUN;
                 end else if (ph != OUT_H - 1) begin 
                    pw <= 0; 
                    ph <= ph + 1;
                    state <= S_RUN;
                end else if (oc != OUT_C - 1) begin 
                    pw <= 0; ph <= 0; oc <= oc + 1; state <= S_RUN;
                end else begin 
                    pw <= 0; ph <= 0; oc <= 0;
                    done <= 1'b1;
                    state <= S_IDLE;
                end 
           end
           default : state <= S_IDLE;           
       endcase
    end 
   end
   
    // le MAC
    dsp #(
        .A_WIDTH(ACT_W),
        .B_WIDTH(W_W),
        .P_WIDTH(ACC_W)
    ) u_dsp (
        .clk      (clk),
        .rstn     (rstn),
        .ce       (s1_valid),
        .first_mac(s1_first),
        .A        (x_eff),
        .B        (w_data),
        .C        (bias_ext),
        .P        (acc)
    );
    
    // la requantification
    requant #(
        .ACC_W(ACC_W),
        .ACT_W(ACT_W),
        .SHIFT(SHIFT),   
        .RELU (RELU)
    ) u_requant (
        .acc(acc),
        .y  (y)
    );
    
    
    // resultat
    assign out_data = best;
    
endmodule
       
    
    

