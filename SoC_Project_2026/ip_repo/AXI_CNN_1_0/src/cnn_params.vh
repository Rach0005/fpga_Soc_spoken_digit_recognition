// Généré par le notebook
`ifndef CNN_PARAMS_VH
`define CNN_PARAMS_VH
`define ACT_W 16
`define W_W 8
`define B_W 32
`define ACC_W 48
`define NUM_LAYERS 5
`define S_IN 13
`define IN_H 61
`define IN_W 20
`define IN_C 1
// L0 conv2d : conv relu=1 pool=1
`define L0_IS_CONV 1
`define L0_IN_H 61
`define L0_IN_W 20
`define L0_IN_C 1
`define L0_OUT_C 16
`define L0_OUT_H 30
`define L0_OUT_W 10
`define L0_RELU 1
`define L0_POOL 1
`define L0_SHIFT 8
`define L0_W_DEPTH 144
`define L0_N_IN 1220
// L1 conv2d_1 : conv relu=1 pool=1
`define L1_IS_CONV 1
`define L1_IN_H 30
`define L1_IN_W 10
`define L1_IN_C 16
`define L1_OUT_C 32
`define L1_OUT_H 15
`define L1_OUT_W 5
`define L1_RELU 1
`define L1_POOL 1
`define L1_SHIFT 6
`define L1_W_DEPTH 4608
`define L1_N_IN 4800
// L2 conv2d_2 : conv relu=1 pool=1
`define L2_IS_CONV 1
`define L2_IN_H 15
`define L2_IN_W 5
`define L2_IN_C 32
`define L2_OUT_C 64
`define L2_OUT_H 7
`define L2_OUT_W 2
`define L2_RELU 1
`define L2_POOL 1
`define L2_SHIFT 8
`define L2_W_DEPTH 18432
`define L2_N_IN 2400
// L3 dense : dense relu=1 pool=0
`define L3_IS_CONV 0
`define L3_IN_H 7
`define L3_IN_W 2
`define L3_IN_C 64
`define L3_OUT_C 64
`define L3_OUT_H 1
`define L3_OUT_W 1
`define L3_RELU 1
`define L3_POOL 0
`define L3_SHIFT 8
`define L3_W_DEPTH 57344
`define L3_N_IN 896
// L4 dense_1 : dense relu=0 pool=0
`define L4_IS_CONV 0
`define L4_IN_H 1
`define L4_IN_W 1
`define L4_IN_C 64
`define L4_OUT_C 12
`define L4_OUT_H 1
`define L4_OUT_W 1
`define L4_RELU 0
`define L4_POOL 0
`define L4_SHIFT 8
`define L4_W_DEPTH 768
`define L4_N_IN 64
`endif
