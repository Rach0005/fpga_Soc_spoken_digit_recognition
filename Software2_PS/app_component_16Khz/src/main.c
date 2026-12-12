#include <string.h>
#include "xparameters.h"
#include "../audio_functions.h"
#include "xaxidma.h"
#include "xiicps.h"
#include "xil_printf.h"
#include "xil_cache.h"
#include "xgpio.h"
#include "mel_weights.h"
#include <stdint.h>
#include <math.h>
#include <limits.h>
#include "xil_io.h"
#include "xil_types.h"
#include "xparameters.h"
#include "audio_prompts.h"
#include "audio_prompts.c"

#include "cnn_test_vectors.h"
#define GLOBAL_TIMER_BASE 0xF8F00200U
void Init_GlobalTimer(void)
{
    u32 control = Xil_In32(GLOBAL_TIMER_BASE + 0x08);
    Xil_Out32(GLOBAL_TIMER_BASE + 0x08, control | 1U);
}

u64 Get_Time(void)
{
    u32 high, low;

    do
    {
        high = Xil_In32(GLOBAL_TIMER_BASE + 0x04);
        low  = Xil_In32(GLOBAL_TIMER_BASE);

    } while (high != Xil_In32(GLOBAL_TIMER_BASE + 0x04));

    return ((u64)high << 32) | low;
}
#define IIC_ADDR XPAR_XIICPS_0_BASEADDR
#define INPUT_BASEADDR XPAR_AXI_GPIO_0_BASEADDR
#define OUTPUT_BASEADDR XPAR_AXI_GPIO_1_BASEADDR
#define DMA_BASEADDR XPAR_XAXIDMA_0_BASEADDR
#define DMA_CNN_BASEADDR XPAR_AXI_DMA_1_BASEADDR


#define CNN_OUTPUT_SIZE 12
#define CNN_OUTPUT_BYTES (CNN_OUTPUT_SIZE * sizeof(u16))
#define BUFFER_SIZE 1024
#define CH_BTW 2
#define CH_SW 1
#define CH_LED 1

#define FS_CODEC     16000
#define FS_MODEL     16000

#include <math.h>

#define FRAME_LEN   512
#define FRAME_STEP  256
#define FFT_LEN     512
#define N_MEL       20
#define N_FRAMES ((WINDOW_SIZE - FRAME_LEN) / FRAME_STEP + 1)
#define PI 3.14159265358979323846f

u8 RxBuffer [BUFFER_SIZE] __attribute__ (( aligned ( 64 )));
u8 TxBuffer [BUFFER_SIZE] __attribute__ (( aligned ( 64 )));

XAxiDma AxiDma;
XIicPs IicPs;
XGpio GpioIn, GpioOut;
XAxiDma AxiDma_CNN;

/* Initialisation */
void Init_System ( void )
    {
    XGpio_Initialize (&GpioIn, INPUT_BASEADDR);
    XGpio_Initialize (&GpioOut, OUTPUT_BASEADDR);

    XGpio_SetDataDirection (&GpioIn, CH_SW, 0xF );
    XGpio_SetDataDirection (&GpioOut, CH_LED, 0x0 );

    Init_IIC (&IicPs, IIC_ADDR);
    init_codecReg (&IicPs);

    Init_AXI_DMA (&AxiDma, DMA_BASEADDR);
    Init_AXI_DMA (&AxiDma_CNN, DMA_CNN_BASEADDR);

    memset (RxBuffer, 0 , BUFFER_SIZE);
    memset (TxBuffer, 0 , BUFFER_SIZE);
    }

void dma_fail ( char * message , u32 blocks )
    {
    xil_printf ( "Erreur DMA : %s , bloc %d \r\n " ,
    message, blocks);
    while ( 1 );
    }
#define WINDOW_SIZE  16000 // frequenc de'echaltillonage des donnes sur lesquelles est enraine le CNN
#define HOP_SIZE     1600  // 100 ms inference chaque les 100 ms
// Buffer audio manipulé par le CPU
float AudioBuffer[WINDOW_SIZE];
// Bloc des nouveaux échantillons (100 ms)
float NewSamples[HOP_SIZE];
// function role : update the last 100 ms in teh 1s audio buffer

u32 audio_count = 0;
u32 new_count = 0;

// TEST
void Test_AudioBuffer(void)
{
    float max = 0.0f;
    float val;

    for (u32 i = 0; i < WINDOW_SIZE; i++)
    {
        val = AudioBuffer[i];

        if (val < 0)
            val = -val;

        if (val > max)
            max = val;
    }

    xil_printf("Peak amplitude: %d / 10000\r\n",
               (int)(max * 10000.0f));
}

void Update_AudioBuffer(void)
{
    // Décaler les anciens échantillons
    memmove(
        AudioBuffer,
        &AudioBuffer[HOP_SIZE],
        (WINDOW_SIZE - HOP_SIZE) * 4
    );

    // Ajouter les nouveaux échantillons
    memcpy(
        &AudioBuffer[WINDOW_SIZE - HOP_SIZE],
        NewSamples,
        HOP_SIZE * 4
    );
}

// initialsationd ela fentre hamming sera faite unes eule fois au debut du main
float HannWindow[FRAME_LEN];

void Init_HannWindow(void)
{
    for (u32 n = 0; n < FRAME_LEN; n++)
    {
        HannWindow[n] = 0.5f -
            0.5f * cosf(2.0f * PI * n / FRAME_LEN);
    }
}


float FrameBuffer[FRAME_LEN];

void Prepare_Frame(u32 frame_index)
{
    u32 start = frame_index * FRAME_STEP;

    for (u32 n = 0; n < FRAME_LEN; n++)
    {
        FrameBuffer[n] =
            AudioBuffer[start + n] * HannWindow[n];
    }
}

float FFT_Real[FFT_LEN];
float FFT_Imag[FFT_LEN];
float Twiddle_Real[FFT_LEN / 2];
float Twiddle_Imag[FFT_LEN / 2];
float PowerSpectrum[FFT_LEN / 2 + 1];
float MelEnergy[N_MEL];


//  la data d'entree de modele est quantiife  1:2:13 signe:integer:fraction
// saturation if we exceed the max or the min we can represent



void Init_FFT(void)
{
    for (u32 k = 0; k < FFT_LEN / 2; k++)
    {
        float angle = -2.0f * PI * k / FFT_LEN;

        Twiddle_Real[k] = cosf(angle);
        Twiddle_Imag[k] = sinf(angle);
    }
}
void Bit_Reversal(void)
{
    u32 j = 0;

    for (u32 i = 1; i < FFT_LEN; i++)
    {
        u32 bit = FFT_LEN >> 1;

        while (j & bit)
        {
            j ^= bit;
            bit >>= 1;
        }

        j ^= bit;

        if (i < j)
        {
            float temp;

            temp = FFT_Real[i];
            FFT_Real[i] = FFT_Real[j];
            FFT_Real[j] = temp;

            temp = FFT_Imag[i];
            FFT_Imag[i] = FFT_Imag[j];
            FFT_Imag[j] = temp;
        }
    }
}

void Compute_FFT(void)
{
    // Réorganisation des entrées
    Bit_Reversal();
    // Parcours des 9 étages
    for (u32 len = 2; len <= FFT_LEN; len *= 2)
    {
        u32 half = len / 2;
        u32 step = FFT_LEN / len;
        // Parcours des groupes
        for (u32 i = 0; i < FFT_LEN; i += len)
        {
            // Butterflies
            for (u32 j = 0; j < half; j++)
            {
                u32 a = i + j;
                u32 b = a + half;

                u32 k = j * step;

                float wr = Twiddle_Real[k];
                float wi = Twiddle_Imag[k];

                // Multiplication complexe : b * W
                float tr = FFT_Real[b] * wr
                         - FFT_Imag[b] * wi;

                float ti = FFT_Real[b] * wi
                         + FFT_Imag[b] * wr;

                // Butterfly
                FFT_Real[b] = FFT_Real[a] - tr;
                FFT_Imag[b] = FFT_Imag[a] - ti;

                FFT_Real[a] = FFT_Real[a] + tr;
                FFT_Imag[a] = FFT_Imag[a] + ti;
            }
        }
    }
}

void Compute_PowerSpectrum(void)
{
    for (u32 k = 0; k <= FFT_LEN / 2; k++)
    {
        PowerSpectrum[k] =
            FFT_Real[k] * FFT_Real[k] +
            FFT_Imag[k] * FFT_Imag[k];
    }
}

void Apply_MelFilters(void)
{
    for (u32 m = 0; m < N_MEL; m++)
    {
        float sum = 0.0f;

        for (u32 k = 0; k <= FFT_LEN / 2; k++)
        {
            sum += PowerSpectrum[k] * MEL_W[k][m];
        }

        MelEnergy[m] = sum;
    }
}
int16_t float_to_q2_13(float x)
{
    long q = lroundf(x * 8192.0f);  // cette valeur correpson au facteur d'echelle 2^13
    // arrondi en s'eloignant de zero
    if (q > INT16_MAX) q = INT16_MAX;
    if (q < INT16_MIN) q = INT16_MIN;

    return (int16_t)q;
}

#define CNN_INPUT_SIZE (N_FRAMES * N_MEL)
#define MEAN (-4.876829f)
#define STD   4.9804883f  // pour normalsier l'entre du CNN
s16 CNN_Input[CNN_INPUT_SIZE] __attribute__((aligned(64)));
u16 CNN_Output[CNN_OUTPUT_SIZE] __attribute__((aligned(64)));

void Compute_LogMel(void)
{
    for (u32 t = 0; t < N_FRAMES; t++)
    {
        Prepare_Frame(t);
        // 2. Initialisation des entrees FFT
        for (u32 n = 0; n < FFT_LEN; n++)
        {
            FFT_Real[n] = FrameBuffer[n];
            FFT_Imag[n] = 0.0f;
        }
        // 3. Calcul FFT
        Compute_FFT();
        // 4. Spectre de puissance
        Compute_PowerSpectrum();
        // Filtres Mel et Logarithme
        Apply_MelFilters();
        for (u8 n_mel = 0; n_mel <N_MEL; n_mel++){
            // Logarithme
            float logmel = logf(MelEnergy[n_mel] + 1e-6f);
            // Normalised
            float normalized = (logmel - MEAN) / STD;
            // Quantified
            CNN_Input[t * N_MEL + n_mel] = float_to_q2_13(normalized);
        } 
    }
}

void Test_PowerSpectrum(void)
{
    u32 max_index = 0;
    float max_power = 0.0f;

    for (u32 k = 1; k <= FFT_LEN / 2; k++)
    {
        if (PowerSpectrum[k] > max_power)
        {
            max_power = PowerSpectrum[k];
            max_index = k;
        }
    }

    u32 frequency = max_index * FS_MODEL / FFT_LEN;

    xil_printf("Peak index: %d | Frequency: %d Hz\r\n",
               max_index, frequency);
}

void CNN_Inference(void)
{
    int status;

    /* 1. Preparation des caches */

    Xil_DCacheFlushRange(
        (UINTPTR)CNN_Input,
        sizeof(CNN_Input)
    );

    Xil_DCacheInvalidateRange(
        (UINTPTR)CNN_Output,
        sizeof(CNN_Output)
    );

    /* 2. Preparer la reception des 12 resultats */

    status = XAxiDma_SimpleTransfer(
        &AxiDma_CNN,
        (UINTPTR)CNN_Output,
        CNN_OUTPUT_BYTES,
        XAXIDMA_DEVICE_TO_DMA
    );

    if (status != XST_SUCCESS)
    {
        dma_fail("CNN S2MM", 0);
    }

    /* 3. Envoyer les 1220 coefficients au CNN */

    status = XAxiDma_SimpleTransfer(
        &AxiDma_CNN,
        (UINTPTR)CNN_Input,
        sizeof(CNN_Input),
        XAXIDMA_DMA_TO_DEVICE
    );

    if (status != XST_SUCCESS)
    {
        dma_fail("CNN MM2S", 0);
    }

    /* 4. Attendre la fin de l'envoi */

    while (XAxiDma_Busy(
        &AxiDma_CNN,
        XAXIDMA_DMA_TO_DEVICE
    ));

    /* 5. Attendre les resultats du CNN */

    while (XAxiDma_Busy(
        &AxiDma_CNN,
        XAXIDMA_DEVICE_TO_DMA
    ));

    /* 6. Recuperer les resultats depuis la DDR */

    Xil_DCacheInvalidateRange(
        (UINTPTR)CNN_Output,
        sizeof(CNN_Output)
    );
}

u8 capture_done = 0;
u32 CNN_Predict(void)
{
    u32 predicted_class = 0;

    CNN_Inference();

    for (u32 i = 1; i < CNN_OUTPUT_SIZE; i++)
    {
        if ((s16)CNN_Output[i] >
            (s16)CNN_Output[predicted_class])
        {
            predicted_class = i;
        }
    }

    return predicted_class;
}

#define RECORD_SECONDS  7
#define RECORD_SAMPLES  (RECORD_SECONDS * FS_MODEL)
#define MAX_PREDICTIONS ((RECORD_SAMPLES - WINDOW_SIZE) / HOP_SIZE + 1)
u8 Predictions[MAX_PREDICTIONS];
s16 AllScores[MAX_PREDICTIONS][CNN_OUTPUT_SIZE];
u32 prediction_count = 0;
u8 recording = 0;
void Start_Recording(void)
{
    prediction_count = 0;
    audio_count = 0;
    new_count = 0;
    memset(AudioBuffer, 0, sizeof(AudioBuffer));
    memset(NewSamples, 0, sizeof(NewSamples));
    memset(Predictions, 0, sizeof(Predictions));
    memset(AllScores, 0, sizeof(AllScores));
    xil_printf("\r\nRecording started!\r\n");
    xil_printf("Play the four digits now...\r\n");
    recording = 1;
}

void Save_Prediction(u32 predicted_class)
{
    if (prediction_count >= MAX_PREDICTIONS)
        return;
    // Sauvegarder la classe predite
    Predictions[prediction_count] =
        (u8)predicted_class;
    // Sauvegarder les 12 scores
    for (u32 k = 0; k < CNN_OUTPUT_SIZE; k++)
    {
        AllScores[prediction_count][k] =
            (s16)CNN_Output[k];
    }
    prediction_count++;
}

void Export_Predictions(void)
{
    xil_printf("\r\nCSV_START\r\n");

    for (u32 i = 0; i < prediction_count; i++)
    {
        // Index et classe predite
        xil_printf("%d,%d", i, Predictions[i]);

        // Scores des 12 classes
        for (u32 k = 0; k < CNN_OUTPUT_SIZE; k++)
        {
            xil_printf(",%d", AllScores[i][k]);
        }

        xil_printf("\r\n");
    }

    xil_printf("CSV_END\r\n");
}
void Process_RxBuffer(void)
{
    s32 sample;
    if (!recording)
        return;
    for (u32 i = 0; i < BUFFER_SIZE; i += 8)
    {
        // Recuperer un echantillon du canal gauche
        memcpy(&sample, &RxBuffer[i], sizeof(s32));
        // Conversion en float et normalisation
        NewSamples[new_count] = (float)sample / 8388608.0f;
        // Incrementer les compteurs
        new_count++;
        if (audio_count < WINDOW_SIZE)
        {
            audio_count++;
        }
        // Si 100 ms de signal sont disponibles
        if (new_count == HOP_SIZE)
        {
            Update_AudioBuffer();
            new_count = 0;
            // Verifier si une seconde complete est disponible
            if (audio_count >= WINDOW_SIZE)
            {
                u64 start = Get_Time();
                Compute_LogMel();
                u64 end = Get_Time();
                u32 time_us = (u32)((end - start) * 1000000.0 / 333333343.5);
                xil_printf("Processing time: %u.%03u ms\r\n",
                        time_us / 1000, time_us % 1000);
                // Envoyer les 1220 coefficients vers le CNN et receoir les 12 proba   
                    // Inference
                u32 predicted_class = CNN_Predict();

                // Sauvegarde des resultats
                Save_Prediction(predicted_class);

                // Fin des 61 inferences
                if (prediction_count == MAX_PREDICTIONS)
                {
                    recording = 0;
                    break;
                }

            }
        }
    }
}
typedef enum
{   CODE_IDLE,
    CODE_INCOMPLETE,
    CODE_DENIED,
    CODE_GRANTED

} AccessResult;

#include "PmodOLED.h"
#define OLED_BASEADDR XPAR_PMODOLED_0_BASEADDR
#define OLED_GPIO_BASEADDR 0x40000000U
#define OLED_SPI_BASEADDR  0x40010000U
PmodOLED Oled;
void Init_OLED(void)
{
    OLED_Begin(
        &Oled,
        OLED_GPIO_BASEADDR,
        OLED_SPI_BASEADDR,
        0,
        0
    );

    OLED_SetCharUpdate(&Oled, 0);

    OLED_ClearBuffer(&Oled);

    OLED_Update(&Oled);
}
void OLED_ShowStatus(char *status)
{
    OLED_ClearBuffer(&Oled);

    OLED_SetCursor(&Oled, 3, 0);

    OLED_PutString(&Oled, "NEUROLOCK");

    OLED_SetCursor(&Oled, 0, 2);

    OLED_PutString(&Oled, status);

    OLED_Update(&Oled);
}

void OLED_ShowCode(u8 code[4])
{
    char text[5];
    for (u32 i = 0; i < 4; i++)
    {
        text[i] = code[i] + '0';
    }
    text[4] = '\0';
    xil_printf("[OLED] ClearBuffer\r\n");
    OLED_ClearBuffer(&Oled);
    xil_printf("[OLED] SetCursor 1\r\n");
    OLED_SetCursor(&Oled, 1, 0);
    xil_printf("[OLED] PutString 1\r\n");
    OLED_PutString(&Oled, "DETECTED CODE");
    xil_printf("[OLED] SetCursor 2\r\n");
    OLED_SetCursor(&Oled, 6, 2);
    xil_printf("[OLED] PutString 2\r\n");
    OLED_PutString(&Oled, text);
    xil_printf("[OLED] Update START\r\n");
    OLED_Update(&Oled);
    xil_printf("[OLED] Update DONE\r\n");
}


AccessResult Analyze_Predictions(void)
{
    u8 filtered[MAX_PREDICTIONS];
    u8 code[4];

    const u8 secret_code[4] = {9, 6, 7, 1};
    
    // Structure representant un groupe de predictions
    typedef struct
    {
        u8 digit;
        u32 count;
        u32 position;
    } DigitGroup;

    DigitGroup groups[MAX_PREDICTIONS];

    u32 group_count = 0;
    u32 i = 0;

    // ==================================================
    // 1. Filtre majoritaire sur 5 predictions
    // ==================================================
    for (u32 n = 0; n < prediction_count; n++)
    {
        u32 votes[CNN_OUTPUT_SIZE] = {0};
        for (int j = -1; j <= 1; j++)
        {
            int index = (int)n + j;
            if (index >= 0 &&
                index < (int)prediction_count)
            {
                votes[Predictions[index]]++;
            }
        }

        u8 best = Predictions[n];

        for (u32 k = 0; k < CNN_OUTPUT_SIZE; k++)
        {
            if (votes[k] > votes[best])
            {
                best = k;
            }
        }

        filtered[n] = best;
    }

    // ==================================================
    // 2. Identifier tous les groupes de chiffres
    // ==================================================

    while (i < prediction_count)
    {
        u8 digit = filtered[i];

        u32 start = i;
        u32 count = 0;

        while (i < prediction_count &&
               filtered[i] == digit)
        {
            count++;
            i++;
        }

        // Ignorer le silence et les groupes trop courts
        if (digit <= 9 && count >= 3)
        {
            groups[group_count].digit = digit;
            groups[group_count].count = count;
            groups[group_count].position = start;

            group_count++;
        }
    }

    // ==================================================
    // 3. Afficher les groupes detectes
    // ==================================================

    xil_printf("\r\nDetected groups:\r\n");

    for (u32 n = 0; n < group_count; n++)
    {
        xil_printf(
            "Digit: %d | Count: %d | Position: %d\r\n",
            groups[n].digit,
            groups[n].count,
            groups[n].position
        );
    }

    // Refuser si moins de 4 groupes
    if (group_count < 4)
    {
        xil_printf("Not enough digits detected\r\n");

        XGpio_DiscreteWrite(&GpioOut, CH_LED, 0);

        return CODE_INCOMPLETE;
    }

    // ==================================================
    // 4. Trier les groupes par importance decroissante
    // ==================================================

    for (u32 a = 0; a < group_count; a++)
    {
        for (u32 b = a + 1; b < group_count; b++)
        {
            if (groups[b].count > groups[a].count)
            {
                DigitGroup temp = groups[a];

                groups[a] = groups[b];
                groups[b] = temp;
            }
        }
    }

    // Les 4 premiers groupes sont maintenant
    // les 4 groupes les plus dominants

    // ==================================================
    // 5. Retablir l'ordre chronologique
    // ==================================================

    for (u32 a = 0; a < 4; a++)
    {
        for (u32 b = a + 1; b < 4; b++)
        {
            if (groups[b].position < groups[a].position)
            {
                DigitGroup temp = groups[a];

                groups[a] = groups[b];
                groups[b] = temp;
            }
        }
    }

    // ==================================================
    // 6. Construire et afficher le code predit
    // ==================================================

    xil_printf("\r\nPredicted code: ");

    for (u32 n = 0; n < 4; n++)
    {
        code[n] = groups[n].digit;

        xil_printf("%d", code[n]);
    }

    xil_printf("\r\n");
    OLED_ShowCode(code);

    // ==================================================
    // 7. Verification du code secret
    // ==================================================

    if (memcmp(code, secret_code, sizeof(code)) == 0)
    {
        xil_printf("ACCESS GRANTED\r\n");

        XGpio_DiscreteWrite(&GpioOut, CH_LED, 15);
        return CODE_GRANTED;
    }
    else
    {
        xil_printf("ACCESS DENIED\r\n");

        XGpio_DiscreteWrite(&GpioOut, CH_LED, 0);
        return CODE_DENIED;
    }
}
///  TSEETE LA FFT 
void Test_FFT(void)
{
    // Générer une sinusoïde de 1 kHz
    for (u32 n = 0; n < FFT_LEN; n++)
    {
        FFT_Real[n] = sinf(
            2.0f * PI * 1000.0f * n / FS_MODEL
        );

        FFT_Imag[n] = 0.0f;
    }

    Compute_FFT();
    Compute_PowerSpectrum();

    // Rechercher le pic fréquentiel
    u32 max_index = 0;
    float max_power = 0.0f;

    for (u32 k = 0; k <= FFT_LEN / 2; k++)
    {
        if (PowerSpectrum[k] > max_power)
        {
            max_power = PowerSpectrum[k];
            max_index = k;
        }
    }

    u32 frequency = max_index * FS_MODEL / FFT_LEN;

    xil_printf("FFT TEST\r\n");
    xil_printf("Peak index: %d\r\n", max_index);
    xil_printf("Frequency: %d Hz\r\n", frequency);
    xil_printf("Peak power: %d\r\n", (int)max_power);
}
/// test LOGMEL
void Test_LogMel(void)
{
    for (u32 n = 0; n < WINDOW_SIZE; n++)
    {
        double angle =
            2.0 * 3.14159265358979323846
            * 1000.0 * n / 16000.0;

        AudioBuffer[n] = (float)(0.5 * sin(angle));
    }

    Compute_LogMel();

    xil_printf("LOGMEL_START\r\n");

    for (u32 i = 0; i < N_FRAMES * N_MEL; i++)
    {
        xil_printf("%d\r\n", (s32)CNN_Input[i]);
    }

    xil_printf("LOGMEL_END\r\n");
}

void Test_CNN_DMA1(void)
{
    u16 expected[CNN_OUTPUT_SIZE] = {0};
    u32 errors = 0;

    xil_printf("\r\n=== CNN DMA TEST ===\r\n");

    // 1. Generer les 1220 valeurs de test
    for (u32 i = 0; i < CNN_INPUT_SIZE; i++)
    {
        CNN_Input[i] = (s16)i;
    }

    // 2. Calculer les resultats attendus sur le PS
    for (u32 i = 0; i < CNN_INPUT_SIZE; i++)
    {
        u32 k = i % CNN_OUTPUT_SIZE;

        expected[k] = (u16)(expected[k] + (u16)CNN_Input[i]);
    }

    // 3. Envoyer les donnees au PL et recuperer les resultats
    xil_printf("Starting CNN inference...\r\n");

    CNN_Inference();

    xil_printf("Inference completed.\r\n");

    // 4. Comparer les resultats FPGA et PS
    for (u32 k = 0; k < CNN_OUTPUT_SIZE; k++)
    {
        xil_printf("Output %d : FPGA = %u | REF = %u\r\n",
                   k, (u16)CNN_Output[k], expected[k]);

        if ((u16)CNN_Output[k] != expected[k])
        {
            errors++;
        }
    }

    // 5. Verdict final
    if (errors == 0)
    {
        xil_printf("TEST CNN DMA : PASS\r\n");
    }
    else
    {
        xil_printf("TEST CNN DMA : FAIL\r\n");
        xil_printf("Number of errors : %u\r\n", errors);
    }
}

void Test_CNN_DMA2(void)
{
    u32 predicted_class = 0;

    xil_printf("\r\n=== REAL CNN TEST ===\r\n");

    // 1. Charger les 1220 valeurs en DDR
    for (u32 i = 0; i < CNN_INPUT_SIZE; i++)
    {
        CNN_Input[i] = test_input[i];
    }

    // 2. Lancer l'inference
    xil_printf("Starting CNN inference...\r\n");

    u64 t_start = Get_Time();

    CNN_Inference();

    u64 t_end = Get_Time();

    xil_printf("Inference completed.\r\n");

    // 3. Afficher les sorties et calculer Argmax
    for (u32 i = 0; i < CNN_OUTPUT_SIZE; i++)
    {
        int16_t value = (int16_t)CNN_Output[i];

        xil_printf("Output %d : %d\r\n", i, value);

        if (value > (int16_t)CNN_Output[predicted_class])
        {
            predicted_class = i;
        }
    }

    // 4. Mesurer la latence
    u32 latency_us = (u32)(
        (double)(t_end - t_start)
        * 1000000.0 / 333333343.5
    );

    xil_printf("\r\nInference latency : %u us\r\n",
               latency_us);

    // 5. Comparaison des predictions
    xil_printf("FPGA prediction  : %d\r\n",
               predicted_class);

    xil_printf("Keras prediction : %d\r\n",
               EXPECTED_CLASS);

    if (predicted_class == EXPECTED_CLASS)
    {
        xil_printf("TEST CNN : PASS\r\n");
    }
    else
    {
        xil_printf("TEST CNN : FAIL\r\n");
    }
}



/* Transfert audio */
void Audio_Loopback ( void )
    {
    /* Préparer la réception */
    Xil_DCacheInvalidateRange ((UINTPTR)RxBuffer, BUFFER_SIZE);

    if ( XAxiDma_SimpleTransfer (&AxiDma, (UINTPTR)RxBuffer,
    BUFFER_SIZE, XAXIDMA_DEVICE_TO_DMA)
    != XST_SUCCESS)
    dma_fail ( "S2MM" , 0 );

    /* Envoyer les données précédentes */
    Xil_DCacheFlushRange ((UINTPTR)TxBuffer, BUFFER_SIZE);

    if ( XAxiDma_SimpleTransfer (&AxiDma, (UINTPTR)TxBuffer,
    BUFFER_SIZE, XAXIDMA_DMA_TO_DEVICE)
    != XST_SUCCESS)
    dma_fail ( "MM2S" , 0 );

    /* Attendre la fin des transferts */
    while ( XAxiDma_Busy (&AxiDma, XAXIDMA_DEVICE_TO_DMA));
    while ( XAxiDma_Busy (&AxiDma, XAXIDMA_DMA_TO_DEVICE));

    /* Récupérer les données reçues */
    Xil_DCacheInvalidateRange ((UINTPTR)RxBuffer, BUFFER_SIZE);

    Process_RxBuffer(); 
    /* Copier les données ADC vers DAC */
    if ( XGpio_DiscreteRead (&GpioIn, CH_SW) & 2U ){
    memset (TxBuffer, 0 , BUFFER_SIZE);
    }
    else{
    memcpy (TxBuffer, RxBuffer, BUFFER_SIZE);
    }
}


// function NeuroLock loop

/* Transfert audio */
#define AUDIO_FRAMES_PER_BUFFER (BUFFER_SIZE / 8U)

void Fill_TxBuffer(const int16_t *samples,
                   u32 length,
                   u32 *position)
{
    s32 sample24;

    for (u32 i = 0; i < AUDIO_FRAMES_PER_BUFFER; i++)
    {
        if (*position < length)
        {
            sample24 = (s32)samples[*position] * 64;

            (*position)++;
        }
        else
        {
            sample24 = 0;
        }
        // Canal gauche
        memcpy(&TxBuffer[i * 8],
               &sample24,
               sizeof(s32));

        // Canal droit
        memcpy(&TxBuffer[i * 8 + 4],
               &sample24,
               sizeof(s32));
    }
}


void Audio_Transfer ( void )
    {
    /* Préparer la réception */
    Xil_DCacheInvalidateRange ((UINTPTR)RxBuffer, BUFFER_SIZE);

    if ( XAxiDma_SimpleTransfer (&AxiDma, (UINTPTR)RxBuffer,
    BUFFER_SIZE, XAXIDMA_DEVICE_TO_DMA)
    != XST_SUCCESS)
    dma_fail ( "S2MM" , 0 );

    /* Envoyer les données précédentes */
    Xil_DCacheFlushRange ((UINTPTR)TxBuffer, BUFFER_SIZE);

    if ( XAxiDma_SimpleTransfer (&AxiDma, (UINTPTR)TxBuffer,
    BUFFER_SIZE, XAXIDMA_DMA_TO_DEVICE)
    != XST_SUCCESS)
    dma_fail ( "MM2S" , 0 );

    /* Attendre la fin des transferts */
    while ( XAxiDma_Busy (&AxiDma, XAXIDMA_DEVICE_TO_DMA));
    while ( XAxiDma_Busy (&AxiDma, XAXIDMA_DMA_TO_DEVICE));

    /* Récupérer les données reçues */

}

void Play_Prompt(const int16_t *samples,
                 u32 length)
{
    u32 position = 0;

    xil_printf("Playing audio prompt...\r\n");

    while (position < length)
    {
        Fill_TxBuffer(
            samples,
            length,
            &position
        );

        Audio_Transfer();
    }

    // Terminer avec du silence

    memset(TxBuffer, 0, BUFFER_SIZE);

    for (u32 i = 0; i < 4; i++)
    {
        Audio_Transfer();
    }

    xil_printf("Audio prompt completed.\r\n");
}

/* Programme principal */
int main ( void )
{
    AccessResult result;
    
    xil_printf("\r\n=== NEUROLOCK ===\r\n");
    u32 sw;
    u32 previous_sw = 0;
    Init_System ();
    Init_HannWindow();
    Init_FFT();
    //Test_FFT();
    //Test_PowerSpectrum();
    //Test_LogMel();
    Init_OLED();
    OLED_ShowStatus("SYSTEM READY");
    Init_GlobalTimer();
    // tetser uniqument l'acces dma avec IP de test 
    //Test_CNN_DMA2();
    while(1){
        result = CODE_IDLE;
        if(XGpio_DiscreteRead (&GpioIn, CH_BTW) & 1U ){  
                     
        XGpio_DiscreteWrite(&GpioOut, CH_LED, 0);
        memset(TxBuffer, 0, BUFFER_SIZE);
        // 2. BIENVENUE DU PASSAGER
        Play_Prompt(audio_boot, AUDIO_BOOT_LEN);
        Play_Prompt(
            audio_instructions,
            AUDIO_INSTRUCTIONS_LEN
        );
        while ( result != CODE_GRANTED )
        {
            // Attendre SW0 = 0

            while (XGpio_DiscreteRead(
                &GpioIn, CH_SW) & 1U)
            {
                Audio_Transfer();
            }

            xil_printf("Waiting for SW0...\r\n");

            // Attendre SW0 = 1

            while (!(XGpio_DiscreteRead(
                &GpioIn, CH_SW) & 1U))
            {
                Audio_Transfer();
            }

            XGpio_DiscreteWrite(&GpioOut, CH_LED, 0);

            // ====================================
            // 4. INVITER LE PASSAGER A PARLER
            // ====================================

            Play_Prompt(
                audio_listening,
                AUDIO_LISTENING_LEN
            );

            // ====================================
            // 5. ACQUISITION ET INFERENCE
            // ====================================

            Start_Recording();

            memset(TxBuffer, 0, BUFFER_SIZE);

            while (recording)
            {
                Audio_Transfer();

                Process_RxBuffer();
            }

            xil_printf("Recording completed!\r\n");

            // ====================================
            // 6. VERIFICATION DU CODE
            // ====================================

            Export_Predictions();
            result = Analyze_Predictions();

            // ====================================
            // 7. REPONSE VOCALE
            // ====================================

            switch (result)
            {
                case CODE_GRANTED:

                    Play_Prompt(
                        audio_granted,
                        AUDIO_GRANTED_LEN
                    );

                    break;

                case CODE_DENIED:

                    Play_Prompt(
                        audio_denied,
                        AUDIO_DENIED_LEN
                    );

                    break;

                case CODE_INCOMPLETE:

                    Play_Prompt(
                        audio_incomplete,
                        AUDIO_INCOMPLETE_LEN
                    );

                    break;
            }

            // ====================================
            // 8. FIN DU SCENARIO SI CODE CORRECT
            // ====================================

            if (result == CODE_GRANTED)
            {
                xil_printf("Capsule unlocked.\r\n");

                memset(TxBuffer, 0, BUFFER_SIZE);

            }
            else{
                        Play_Prompt(audio_retry,AUDIO_RETRY_LEN);
            }


        }

    }

    }

    return 0;
}