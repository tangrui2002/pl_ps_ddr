/******************************************************************************
* Copyright (C) 2023 Advanced Micro Devices, Inc. All Rights Reserved.
* SPDX-License-Identifier: MIT
******************************************************************************/
/*
 * knn_demo.c: ARM vs FPGA K-Nearest Neighbors comparison
 */

#include <stdio.h>
#include "platform.h"
#include "xil_cache.h"
#include "xil_printf.h"
#include "xil_io.h"

#define CTRL_ADDR    0x10000000ULL
#define QUERY_ADDR   0x10000008ULL
#define INPUT_ADDR   0x10000010ULL
#define OUTPUT_ADDR  0x10000800ULL

#define CTRL_GO      0xA5A5A5A5A5A5A5A5ULL
#define CTRL_DONE    0x5A5A5A5A5A5A5A5AULL

#define N_VECTORS    150
#define DIMS         4
#define TOP_K        5

static const u16 iris_data[N_VECTORS][DIMS] = {
    {510,350,140,20},{490,300,140,20},{470,320,130,20},{460,310,150,20},
    {500,360,140,20},{540,390,170,40},{460,340,140,30},{500,340,150,20},
    {440,290,140,20},{490,310,150,10},{540,370,150,20},{480,340,160,20},
    {480,300,140,10},{430,300,110,10},{580,400,120,20},{570,440,150,40},
    {540,390,130,40},{510,350,140,30},{570,380,170,30},{510,380,150,30},
    {540,340,170,20},{510,370,150,40},{460,360,100,20},{510,330,170,50},
    {480,340,190,20},{500,300,160,20},{500,340,160,40},{520,350,150,20},
    {520,340,140,20},{470,320,160,20},{480,310,160,20},{540,340,150,40},
    {520,410,150,10},{550,420,140,20},{490,310,150,20},{500,320,120,20},
    {550,350,130,20},{490,360,140,10},{440,300,130,20},{510,340,150,20},
    {500,350,130,30},{450,230,130,30},{440,320,130,20},{500,350,160,60},
    {510,380,190,40},{480,300,140,30},{510,380,160,20},{460,320,140,20},
    {530,370,150,20},{500,330,140,20},
    {700,320,470,140},{640,320,450,150},{690,310,490,150},{550,230,400,130},
    {650,280,460,150},{570,280,450,130},{630,330,470,160},{490,240,330,100},
    {660,290,460,130},{520,270,390,140},{500,200,350,100},{590,300,420,150},
    {600,220,400,100},{610,290,470,140},{560,290,360,130},{670,310,440,140},
    {560,300,450,150},{580,270,410,100},{620,220,450,150},{560,250,390,110},
    {590,320,480,180},{610,280,400,130},{630,250,490,150},{610,280,470,120},
    {640,290,430,130},{660,300,440,140},{680,280,480,140},{670,300,500,170},
    {600,290,450,150},{570,260,350,100},{550,240,380,110},{550,240,370,100},
    {580,270,390,120},{600,270,510,160},{540,300,450,150},{600,340,450,160},
    {670,310,470,150},{630,230,440,130},{560,300,410,130},{550,250,400,130},
    {550,260,440,120},{610,300,460,140},{580,260,400,120},{500,230,330,100},
    {560,270,420,130},{570,300,420,120},{570,290,420,130},{620,290,430,130},
    {510,250,300,110},{570,280,410,130},
    {630,330,600,250},{580,270,510,190},{710,300,590,210},{630,290,560,180},
    {650,300,580,220},{760,300,660,210},{490,250,450,170},{730,290,630,180},
    {670,250,580,180},{720,360,610,250},{650,320,510,200},{640,270,530,190},
    {680,300,550,210},{570,250,500,200},{580,280,510,240},{640,320,530,230},
    {650,300,550,180},{770,380,670,220},{770,260,690,230},{600,220,500,150},
    {690,320,570,230},{560,280,490,200},{770,280,670,200},{630,270,490,180},
    {670,330,570,210},{720,320,600,180},{620,280,480,180},{610,300,490,180},
    {640,280,560,210},{720,300,580,160},{740,280,610,190},{790,380,640,200},
    {640,280,560,220},{630,280,510,150},{610,260,560,140},{770,300,610,230},
    {630,340,560,240},{640,310,550,180},{600,300,480,180},{690,310,540,210},
    {670,310,510,230},{690,310,510,230},{580,270,510,190},{680,320,590,230},
    {670,330,570,250},{670,300,520,230},{630,250,500,190},{650,300,520,200},
    {620,340,540,230},{590,300,510,180},
};

static const char* get_label(int idx) {
    if (idx < 50)  return "setosa";
    if (idx < 100) return "versicolor";
    return "virginica";
}

static u64 pack_4x16(u16 a, u16 b, u16 c, u16 d) {
    return ((u64)d << 48) | ((u64)c << 32) | ((u64)b << 16) | (u64)a;
}

typedef struct { u32 dist; u16 idx; } knn_result_t;

static void sw_knn(u16* query, u16* dataset, knn_result_t* topk, int n, int dims, int k) {
    for (int i = 0; i < k; i++) { topk[i].dist = 0xFFFFFFFF; topk[i].idx = 0; }
    for (int i = 0; i < n; i++) {
        u32 dist = 0;
        for (int d = 0; d < dims; d++) {
            int diff = (int)query[d] - (int)dataset[i*dims + d];
            if (diff < 0) diff = -diff;
            dist += (u32)(diff * diff);
        }
        int j;
        for (j = k-1; j >= 0 && dist < topk[j].dist; j--);
        j++;
        if (j < k) {
            for (int m = k-1; m > j; m--) topk[m] = topk[m-1];
            topk[j].dist = dist;
            topk[j].idx  = (u16)i;
        }
    }
}

static inline u64 read_cycles(void) {
    u64 val;
    asm volatile("mrs %0, cntpct_el0" : "=r"(val));
    return val;
}

int main()
{
    volatile u64 *ctrl   = (volatile u64 *)CTRL_ADDR;
    volatile u64 *query  = (volatile u64 *)QUERY_ADDR;
    volatile u64 *input  = (volatile u64 *)INPUT_ADDR;
    volatile u64 *output = (volatile u64 *)OUTPUT_ADDR;

    init_platform();
    Xil_DCacheDisable();

    xil_printf("========================================\n\r");
    xil_printf(" ARM vs FPGA  KNN Classifier (Iris)\n\r");
    xil_printf(" Vectors: %d  Dims: %d  K: %d\n\r", N_VECTORS, DIMS, TOP_K);
    xil_printf("========================================\n\r\n\r");

    u16 query_vec[DIMS];
    int query_idx = 0;
    for (int d = 0; d < DIMS; d++) query_vec[d] = iris_data[query_idx][d];
    xil_printf("Query [%d]: {%d,%d,%d,%d}  (true: setosa)\n\r\n\r",
               query_idx, query_vec[0],query_vec[1],query_vec[2],query_vec[3]);

    xil_printf("--- ARM Software ---\n\r");
    knn_result_t sw_topk[TOP_K];
    u16* flat_dataset = (u16*)iris_data;
    u64 t0 = read_cycles();
    sw_knn(query_vec, flat_dataset, sw_topk, N_VECTORS, DIMS, TOP_K);
    u64 t1 = read_cycles();
    for (int i = 0; i < TOP_K; i++)
        xil_printf("  [%d] dist=%d  idx=%d  class=%s\n\r",
                   i, sw_topk[i].dist, sw_topk[i].idx, get_label(sw_topk[i].idx));
    xil_printf("Ticks: %d  (~%d ns @ 100MHz)\n\r\n\r", (u32)(t1-t0), (u32)((t1-t0)*10));

    xil_printf("--- FPGA Hardware ---\n\r");
    Xil_Out64(QUERY_ADDR, pack_4x16(query_vec[0], query_vec[1], query_vec[2], query_vec[3]));
    for (int i = 0; i < N_VECTORS; i++)
        Xil_Out64(INPUT_ADDR + i*8, pack_4x16(iris_data[i][0], iris_data[i][1],
                              iris_data[i][2], iris_data[i][3]));
    // Ensure all writes visible to PL before sending GO
    __asm__ volatile("dsb sy" ::: "memory");
    Xil_Out64(CTRL_ADDR, CTRL_GO);
    __asm__ volatile("dsb sy" ::: "memory");

    u64 t2 = read_cycles();
    int pc = 0;
    while (*ctrl != CTRL_DONE) {
        pc++;
        if (pc > 5000000) {
            xil_printf("TIMEOUT poll=%d CTRL=0x%08X%08X\n\r",
                       pc, (unsigned int)(*ctrl >> 32), (unsigned int)(*ctrl));
            break;
        }
    }
    u64 t3 = read_cycles();
    xil_printf("Ticks: %d  (~%d ns @ 100MHz)\n\r", (u32)(t3-t2), (u32)((t3-t2)*10));
    for (int i = 0; i < TOP_K; i++) {
        u64 word = output[i];
        u32 dist = (u32)(word >> 32);
        u16 idx  = (u16)(word & 0xFFFF);
        xil_printf("  [%d] dist=%d  idx=%d  class=%s\n\r", i, dist, idx, get_label(idx));
    }
    xil_printf("\n\r========================================\n\r");
    cleanup_platform();
    return 0;
}
