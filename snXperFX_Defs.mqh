//+------------------------------------------------------------------+
//|                                              snXperFX_Defs.mqh    |
//|              snXper FX — Core Definitions (enums/consts/structs)  |
//|              Derived from: MT_MT5_Master_Spec v1.0               |
//+------------------------------------------------------------------+
#property copyright "snXper FX"
#property strict

#ifndef SNXPERFX_DEFS_MQH
#define SNXPERFX_DEFS_MQH

//+------------------------------------------------------------------+
//| STRUCTURAL BIAS                                                  |
//+------------------------------------------------------------------+
enum ENUM_BIAS
  {
   BIAS_BULLISH  = 1,
   BIAS_BEARISH  = -1,
   BIAS_NEUTRAL  = 0
  };

//+------------------------------------------------------------------+
//| 5-PHASE STRUCTURAL CYCLE                                         |
//+------------------------------------------------------------------+
enum ENUM_STRUCTURAL_PHASE
  {
   PHASE_1      = 1,   // Corrective pullback to external POI
   PRE_PHASE_2A = 2,   // Arriving at POI; internal liquidity building
   PHASE_2      = 3,   // Institutional interaction; FU candle
   PHASE_3      = 4,   // 3-shift OFB complete; entry zone
   PHASE_4      = 5,   // Expansion impulse underway
   PHASE_5      = 6    // New external structural landmark created
  };

//+------------------------------------------------------------------+
//| TRADE LIFECYCLE STATES                                           |
//+------------------------------------------------------------------+
enum ENUM_TRADE_STATE
  {
   TS_IDLE             = 0,
   TS_POI_WATCH        = 1,
   TS_PRE_PHASE_2A     = 2,
   TS_PHASE_2          = 3,
   TS_ORDER_FLOW_SHIFT = 4,
   TS_ENTRY_PENDING    = 5,
   TS_OPEN_INITIAL     = 6,
   TS_OPEN_RUNNER      = 7,
   TS_BREAK_EVEN       = 8,
   TS_SCALING          = 9,
   TS_CLOSED_WIN       = 10,
   TS_CLOSED_LOSS      = 11,
   TS_CLOSED_BREAKEVEN = 12,
   TS_INVALIDATED      = 13
  };

//+------------------------------------------------------------------+
//| DAILY CYCLE STATES                                               |
//+------------------------------------------------------------------+
enum ENUM_DAILY_CYCLE_STATE
  {
   DC_SYDNEY_RANGE_BUILDING = 0,
   DC_ALGORITHM_RAID        = 1,
   DC_ASIA_RANGE_FORMING    = 2,
   DC_ASIA_EXPANSION        = 3,
   DC_FRANKFURT_RAID        = 4,
   DC_LONDON_OPEN           = 5,
   DC_NY_CROSS_RAID         = 6,
   DC_EXPANSION             = 7,
   DC_LATE_SESSION          = 8,
   DC_DAILY_CLOSE           = 9
  };

//+------------------------------------------------------------------+
//| DAILY CYCLE TYPE                                                 |
//+------------------------------------------------------------------+
enum ENUM_DAILY_CYCLE_TYPE
  {
   DCT_BULLISH      = 1,
   DCT_BEARISH      = -1,
   DCT_UNDETERMINED = 0
  };

//+------------------------------------------------------------------+
//| SESSION MODEL                                                    |
//+------------------------------------------------------------------+
enum ENUM_SESSION_MODEL
  {
   SM_TWO_SIDED = 0,   // Both Asia H and L raided in same day
   SM_ONE_SIDED = 1    // Only one side raided; rare variant
  };

//+------------------------------------------------------------------+
//| POI TYPE                                                         |
//+------------------------------------------------------------------+
enum ENUM_POI_TYPE
  {
   POI_DEMAND = 1,
   POI_SUPPLY = -1
  };

//+------------------------------------------------------------------+
//| ENTRY TYPE                                                       |
//+------------------------------------------------------------------+
enum ENUM_ENTRY_TYPE
  {
   ENTRY_REFINED    = 0,   // M5/M2/M1 precision — preferred
   ENTRY_AGGRESSIVE = 1    // HTF zone only; wider stop; smaller size
  };

//+------------------------------------------------------------------+
//| LIQUIDITY POOL TYPE                                              |
//+------------------------------------------------------------------+
enum ENUM_LIQUIDITY_TYPE
  {
   LIQ_EQUAL_HIGHS    = 0,
   LIQ_EQUAL_LOWS     = 1,
   LIQ_TRENDLINE_HIGH = 2,
   LIQ_TRENDLINE_LOW  = 3,
   LIQ_ASIA_HIGH      = 4,
   LIQ_ASIA_LOW       = 5,
   LIQ_SYDNEY_HIGH    = 6,
   LIQ_SYDNEY_LOW     = 7,
   LIQ_LONDON_HIGH    = 8,
   LIQ_LONDON_LOW     = 9,
   LIQ_PREV_DAY_HIGH  = 10,
   LIQ_PREV_DAY_LOW   = 11,
   LIQ_WEEK_HIGH      = 12,
   LIQ_WEEK_LOW       = 13,
   LIQ_ROUND_NUMBER   = 14
  };

//+------------------------------------------------------------------+
//| ORDER FLOW BREAK TYPE                                            |
//+------------------------------------------------------------------+
enum ENUM_OFB_TYPE
  {
   OFB_NONE     = 0,
   OFB_EXTERNAL = 1,   // First shift
   OFB_INTERNAL = 2,   // Second shift
   OFB_FINAL    = 3    // Third shift — entry permitted
  };

//+------------------------------------------------------------------+
//| BOS STRENGTH                                                     |
//+------------------------------------------------------------------+
enum ENUM_BOS_STRENGTH
  {
   BOS_IMPULSIVE = 0,   // Clean body through level
   BOS_WICK_ONLY = 1    // Wick poke; not confirmed continuation
  };

//+------------------------------------------------------------------+
//| TIMEFRAME CASCADE INDICES                                        |
//+------------------------------------------------------------------+
#define TF_COUNT       11
#define TF_IDX_MONTHLY 0
#define TF_IDX_WEEKLY  1
#define TF_IDX_DAILY   2
#define TF_IDX_H8      3
#define TF_IDX_H4      4   // primary entry TF
#define TF_IDX_H1      5   // confirmation TF
#define TF_IDX_M30     6   // POI zone identification
#define TF_IDX_M15     7   // POI refinement level 1
#define TF_IDX_M5      8   // POI refinement level 2
#define TF_IDX_M2      9   // POI refinement level 3 (ideal)
#define TF_IDX_M1      10  // precision entry candle

//+------------------------------------------------------------------+
//| CONSTANTS                                                        |
//+------------------------------------------------------------------+
// Gold / XAUUSD
#define GOLD_SESSION_OPEN_GMT    23   // Gold daily candle open hour (GMT)
#define GOLD_CLOSE_WARN_GMT      21   // Spread widening window start
#define GOLD_SPREAD_BUFFER_PIPS   4   // Add to stop during close window

// FX majors
#define FX_SESSION_OPEN_GMT      22   // FX daily rollover (GMT)

// Algorithmic windows (GMT hours)
#define ALG_SYDNEY_RAID_HOUR     0
#define ALG_ASIA_T_HIGH_HOUR     3
#define ALG_ASIA_LOW_HOUR        5
#define ALG_FRANKFURT_HOUR       7
#define ALG_NY_CROSS_HOUR        12
#define ALG_LATE_SESSION_HOUR    16
#define ALG_DAILY_CLOSE_HOUR     21

// Risk defaults (overridable via inputs)
#define DEFAULT_MAX_RISK_PCT      1.5
#define DEFAULT_MAX_TOTAL_RISK    3.0
#define DEFAULT_COUNTER_RISK_PCT  0.5
#define DEFAULT_MAX_POSITIONS     3
#define DEFAULT_MIN_RR            10.0
#define DEFAULT_HARD_TP_PIPS      40
#define DEFAULT_GOLD_STOP_MAX      6
#define DAILY_LOSS_LIMIT_PCT       3.0
#define WEEKLY_LOSS_LIMIT_PCT      5.0

// Container limits (fixed-size arrays keep structs POD for MQL5)
#define MAX_LIQUIDITY_POOLS      128
#define MAX_FEEDING_POOLS         16

//+------------------------------------------------------------------+
//| TFState — per-timeframe structural state                         |
//+------------------------------------------------------------------+
struct TFState
  {
   ENUM_BIAS             bias;
   double                externalHigh;
   double                externalLow;
   double                lastBOSPrice;
   datetime              lastBOSTime;
   ENUM_BOS_STRENGTH     bosStrength;
   bool                  chochDetected;
   double                chochPrice;
   datetime              chochTime;
   ENUM_STRUCTURAL_PHASE currentPhase;
   string                timeframeLabel;
   ENUM_TIMEFRAMES       mtPeriod;
  };

//+------------------------------------------------------------------+
//| LiquidityPool                                                    |
//+------------------------------------------------------------------+
struct LiquidityPool
  {
   double              price;
   ENUM_LIQUIDITY_TYPE type;
   datetime            createdTime;
   double              pipDisplacement;
   double              estimatedLots;
   bool                isGrabbed;
   datetime            raidTime;
   string              label;
  };

//+------------------------------------------------------------------+
//| POI — Point of Interest                                          |
//+------------------------------------------------------------------+
struct POI
  {
   double              priceHigh;
   double              priceLow;
   double              precisionLevel;     // "last liquidity left of POI"
   double              fuWick;             // exact liquidity-grab extreme
   ENUM_TIMEFRAMES     originTimeframe;
   ENUM_TIMEFRAMES     refinedTimeframe;
   ENUM_POI_TYPE       type;

   // 4 Criteria — ALL must be true for isValid = true
   bool                c1_lastSellBuyZone;
   bool                c2_freeLiquidityIncoming;
   bool                c3_belowFlipZone;
   bool                c4_precisionLeft;

   bool                isValid;
   double              flipZonePrice;
   LiquidityPool       feedingPools[MAX_FEEDING_POOLS];
   int                 feedingCount;
   datetime            identifiedTime;
   bool                isActive;
  };

//+------------------------------------------------------------------+
//| ProcessChecklist — must be TRUE before order placement           |
//+------------------------------------------------------------------+
struct ProcessChecklist
  {
   bool step1_structureCascade;
   bool step1_timeframeLabelsSet;
   bool step2_phaseIdentified;
   bool step2_correctPhase;
   bool step3_poiIdentified;
   bool step3_allCriteriaPass;
   bool step4_liquidityMapped;
   bool step4_liquidityIncoming;
   bool step5_ofb1_external;
   bool step5_ofb2_internal;
   bool step5_ofb3_final;
   bool step6_entryRefined;
   bool step6_fuCandle;
   bool step7_timeOK;
   bool step7_hardTPSet;
   bool step8_correlationOK;
   bool step8_noImmediateNews;

   //--- Hard gates only — soft rules are advisory
   bool allPass()
     {
      return step1_structureCascade && step2_correctPhase &&
             step3_allCriteriaPass && step5_ofb3_final &&
             step6_fuCandle && step7_timeOK && step8_correlationOK &&
             step8_noImmediateNews;
     }

   string failedStep()
     {
      if(!step1_structureCascade) return "step1_structureCascade";
      if(!step2_correctPhase)     return "step2_correctPhase";
      if(!step3_allCriteriaPass)  return "step3_allCriteriaPass";
      if(!step5_ofb3_final)       return "step5_ofb3_final";
      if(!step6_fuCandle)         return "step6_fuCandle";
      if(!step7_timeOK)           return "step7_timeOK";
      if(!step8_correlationOK)    return "step8_correlationOK";
      if(!step8_noImmediateNews)  return "step8_noImmediateNews";
      return "";
     }
  };

//+------------------------------------------------------------------+
//| TradeRecord — one trade, including full audit trail               |
//+------------------------------------------------------------------+
struct TradeRecord
  {
   ulong               ticketId;
   string              symbol;
   int                 direction;          // 1 = LONG, -1 = SHORT
   double              entryPrice;
   double              stopLoss;
   double              stopLossPips;
   double              tp1;
   double              tp2;
   double              hardTP;
   double              lots;
   double              riskPct;
   double              riskUSD;
   double              rRatio;
   ENUM_ENTRY_TYPE     entryType;
   POI                 poiUsed;
   ENUM_TRADE_STATE    state;
   ProcessChecklist    checklist;
   datetime            openTime;
   datetime            closeTime;
   double              exitPrice;
   double              pnlPips;
   double              pnlUSD;
   bool                stepsFollowed;
   bool                structureCorrect;
   bool                poiValid;
   bool                threeShiftComplete;
   bool                tp1Done;
   string              notes;
   string              failureStep;
  };

//+------------------------------------------------------------------+
//| MarketState — top-level container                                |
//+------------------------------------------------------------------+
struct MarketState
  {
   string                 symbol;
   TFState                tfStack[TF_COUNT];
   ENUM_STRUCTURAL_PHASE  phase;
   ENUM_DAILY_CYCLE_TYPE  dailyCycleType;
   ENUM_SESSION_MODEL     sessionModel;
   ENUM_DAILY_CYCLE_STATE dailyCycleState;
   POI                    activePOI;
   bool                   hasPOI;
   LiquidityPool          liquidityMap[MAX_LIQUIDITY_POOLS];
   int                    liquidityCount;
   ENUM_BIAS              dxyBias;
   ENUM_BIAS              eurusdBias;
   ENUM_BIAS              yenBasketBias;
   ENUM_BIAS              us30Bias;
   double                 dailyOpenPrice;
   double                 sydneyHigh;
   double                 sydneyLow;
   double                 asiaHigh;
   double                 asiaLow;
   double                 londonHigh;
   double                 londonLow;
   double                 tHigh;
   double                 tLow;
   double                 trueHighOfDay;
   double                 trueLowOfDay;
   bool                   tldPrinted;
   bool                   thdPrinted;
   ENUM_TRADE_STATE       tradeState;
   datetime               dayStamp;       // day boundary tracking
  };

//+------------------------------------------------------------------+
//| Runtime risk parameters (resolved from inputs)                   |
//+------------------------------------------------------------------+
struct RiskParams
  {
   double accountBalance;
   double riskPct;
   double maxTotalRisk;
   double counterRiskPct;
   int    maxPositions;
   double hardTPPips;
   double goldStopMax;
  };

#endif // SNXPERFX_DEFS_MQH
//+------------------------------------------------------------------+
