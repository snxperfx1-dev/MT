//+------------------------------------------------------------------+
//|                                                     snXperFX.mq5  |
//|              snXper FX — Multi-module, state-driven MT5 EA        |
//|              Implements MT_MT5_Master_Spec v1.0                  |
//+------------------------------------------------------------------+
#property copyright "snXper FX"
#property link      "https://github.com/snxperfx1-dev/MT"
#property version   "1.00"
#property strict
#property description "Top-down structural, POI + 3-shift order-flow EA with strict process gating."

#include "snXperFX_Defs.mqh"
#include "snXperFX_Utils.mqh"
#include "snXperFX_Structure.mqh"
#include "snXperFX_Session.mqh"
#include "snXperFX_POI.mqh"
#include "snXperFX_Risk.mqh"
#include "snXperFX_Execution.mqh"

//+------------------------------------------------------------------+
//| Input Parameters                                                 |
//+------------------------------------------------------------------+
input group "=== Risk Management ==="
input double  InpRiskPct          = 1.5;     // Max risk % per trade
input double  InpMaxTotalRisk     = 3.0;     // Max total open risk %
input double  InpCounterRiskPct   = 0.5;     // Counter-trend max risk %
input int     InpMaxPositions     = 3;       // Max simultaneous trades
input double  InpHardTPPips       = 40;      // Hard TP pips (fatigue/sleep)
input double  InpGoldStopMax      = 6;       // Max stop pips (Gold refined)

input group "=== Structural Analysis ==="
input bool    InpUseMonthly       = true;    // Include monthly in cascade
input bool    InpUseWeekly        = true;    // Include weekly in cascade
input int     InpEntryTF          = 240;     // Entry timeframe (minutes; 240=H4)
input int     InpRefinementTF     = 2;       // Refinement TF (minutes; 2=M2)

input group "=== Session & Timing ==="
input bool    InpEnforceDeadZone  = true;    // Block entries in Sydney building
input bool    InpRequireNYCross   = false;   // Only enter NY Cross window
input bool    InpAutoHardTP       = true;    // Auto hard TP near close

input group "=== POI Engine ==="
input double  InpFlipZoneTolerance = 2.0;    // Pips tolerance for flip zone
input double  InpFib618            = 0.618;  // Inducement zone start (Fib)
input double  InpFib705            = 0.705;  // Inducement zone end   (Fib)
input bool    InpRequireAllCriteria = true;  // Enforce all 4 POI criteria (HARD)

input group "=== Order Flow ==="
input bool    InpRequire3Shifts   = true;    // Require 3 OFB shifts (else aggressive)
input double  InpAggressiveSizeMult = 0.5;   // Size mult for aggressive entries

input group "=== Correlation ==="
input string  InpDXYSymbol        = "DXY";       // DXY instrument name
input string  InpEURUSDSymbol     = "EURUSD";    // EURUSD symbol
input string  InpUS30Symbol       = "US30";      // US30/DJIA symbol
input string  InpYenBasketSymbol  = "JPYBASKET"; // Yen basket symbol
input bool    InpEnableCorrelation = true;        // Require correlation check

input group "=== Audit ==="
input string  InpLogFile          = "snxper_audit.csv"; // Log file path
input bool    InpLogAllTrades     = true;    // Log every trade (required)
input int     InpReviewInterval   = 100;     // Periodic review interval (trades)

input group "=== Engine ==="
input long    InpMagic            = 374100;  // EA magic number
input bool    InpNewsBlock        = false;   // Treat external news flag as active

//+------------------------------------------------------------------+
//| Globals                                                          |
//+------------------------------------------------------------------+
MarketState      g_ms;
RiskParams       g_rp;
ProcessChecklist g_chk;
TradeRecord      g_activeTrade;

datetime         g_lastBarTime = 0;
ENUM_TIMEFRAMES  g_entryTF     = PERIOD_H4;
ENUM_TIMEFRAMES  g_refinedTF   = PERIOD_M2;

double           g_dailyPnL      = 0.0;
double           g_weeklyPnL     = 0.0;
int              g_consecLosses  = 0;
datetime         g_lastStopTime  = 0;
bool             g_haltTrading   = false;
int              g_tradeCount    = 0;

//+------------------------------------------------------------------+
//| Helpers                                                          |
//+------------------------------------------------------------------+
void ResetChecklist(ProcessChecklist &c)
  {
   c.step1_structureCascade   = false; c.step1_timeframeLabelsSet = false;
   c.step2_phaseIdentified    = false; c.step2_correctPhase       = false;
   c.step3_poiIdentified      = false; c.step3_allCriteriaPass    = false;
   c.step4_liquidityMapped    = false; c.step4_liquidityIncoming  = false;
   c.step5_ofb1_external      = false; c.step5_ofb2_internal      = false;
   c.step5_ofb3_final         = false; c.step6_entryRefined       = false;
   c.step6_fuCandle           = false; c.step7_timeOK             = false;
   c.step7_hardTPSet          = false; c.step8_correlationOK      = false;
   c.step8_noImmediateNews    = false;
  }

void InitTradeRecord(TradeRecord &r)
  {
   r.ticketId = 0; r.symbol = g_ms.symbol; r.direction = 0;
   r.entryPrice = 0; r.stopLoss = 0; r.stopLossPips = 0;
   r.tp1 = 0; r.tp2 = 0; r.hardTP = 0; r.lots = 0;
   r.riskPct = 0; r.riskUSD = 0; r.rRatio = 0;
   r.entryType = ENTRY_REFINED; r.state = TS_IDLE;
   r.openTime = 0; r.closeTime = 0; r.exitPrice = 0;
   r.pnlPips = 0; r.pnlUSD = 0;
   r.stepsFollowed = false; r.structureCorrect = false;
   r.poiValid = false; r.threeShiftComplete = false; r.tp1Done = false;
   r.notes = ""; r.failureStep = "";
  }

//+------------------------------------------------------------------+
//| Build the process checklist from current engine outputs          |
//+------------------------------------------------------------------+
void BuildChecklist(ENUM_OFB_TYPE ofb, bool corrOK, bool fuCandle)
  {
   ResetChecklist(g_chk);

   // Step 1: structural cascade + labels
   g_chk.step1_structureCascade   = (g_ms.tfStack[TF_IDX_H4].bias != BIAS_NEUTRAL);
   g_chk.step1_timeframeLabelsSet = (StringLen(g_ms.tfStack[TF_IDX_H4].timeframeLabel) > 0);

   // Step 2: phase
   g_chk.step2_phaseIdentified = true;
   g_chk.step2_correctPhase    = (g_ms.phase == PHASE_3);

   // Step 3: POI + criteria
   g_chk.step3_poiIdentified   = g_ms.hasPOI;
   g_chk.step3_allCriteriaPass = (g_ms.hasPOI && g_ms.activePOI.isValid);

   // Step 4: liquidity
   g_chk.step4_liquidityMapped   = (g_ms.liquidityCount > 0);
   g_chk.step4_liquidityIncoming = (g_ms.hasPOI &&
      CLiquidityTracker::HasIncomingLiquidity(g_ms,
         (g_ms.activePOI.priceHigh + g_ms.activePOI.priceLow) / 2.0,
         g_ms.activePOI.type));

   // Step 5: 3-shift order flow
   g_chk.step5_ofb1_external = (ofb >= OFB_EXTERNAL);
   g_chk.step5_ofb2_internal = (ofb >= OFB_INTERNAL);
   g_chk.step5_ofb3_final    = (InpRequire3Shifts ? (ofb == OFB_FINAL) : (ofb >= OFB_EXTERNAL));

   // Step 6: refinement + FU candle
   g_chk.step6_entryRefined = (g_ms.hasPOI && g_ms.activePOI.precisionLevel > 0.0);
   g_chk.step6_fuCandle     = fuCandle;

   // Step 7: timing
   bool deadZone = InpEnforceDeadZone && CSessionModule::IsDeadZone(g_ms.symbol);
   bool nyOK     = (!InpRequireNYCross || g_ms.dailyCycleState == DC_NY_CROSS_RAID);
   g_chk.step7_timeOK    = (!deadZone && nyOK);
   g_chk.step7_hardTPSet = (!CSessionModule::IsNearClose(g_ms.symbol) || InpAutoHardTP);

   // Step 8: correlation + news
   g_chk.step8_correlationOK   = corrOK;
   g_chk.step8_noImmediateNews = !InpNewsBlock;
  }

//+------------------------------------------------------------------+
//| Refresh correlated-instrument biases                             |
//+------------------------------------------------------------------+
void UpdateCorrelationBiases()
  {
   g_ms.dxyBias       = CCorrelationFilter::DeriveBias(InpDXYSymbol);
   g_ms.eurusdBias    = CCorrelationFilter::DeriveBias(InpEURUSDSymbol);
   g_ms.us30Bias      = CCorrelationFilter::DeriveBias(InpUS30Symbol);
   g_ms.yenBasketBias = CCorrelationFilter::DeriveBias(InpYenBasketSymbol);
  }

//+------------------------------------------------------------------+
//| Maintain the active POI candidate                                |
//+------------------------------------------------------------------+
void MaintainPOI()
  {
   TFState entryTF = g_ms.tfStack[TF_IDX_H4];

   // Choose candidate direction from HTF bias (demand for bull, supply for bear)
   ENUM_POI_TYPE type = (entryTF.bias == BIAS_BEARISH) ? POI_SUPPLY : POI_DEMAND;

   if(!g_ms.hasPOI || !g_ms.activePOI.isActive)
     {
      POI cand;
      InitPOI(cand);
      if(CPOIEngine::BuildCandidate(g_ms, entryTF, g_refinedTF, type, cand))
        {
         g_ms.activePOI = cand;
         g_ms.hasPOI    = true;
        }
     }

   if(g_ms.hasPOI)
     {
      CPOIEngine::Validate(g_ms.activePOI, g_ms, entryTF,
                           InpFib618, InpFib705, InpRequireAllCriteria);

      // Invalidate if blown through impulsively
      if(CPhaseEngine::PriceBlowsThroughPOI(g_ms, g_ms.symbol))
        {
         g_ms.hasPOI            = false;
         g_ms.activePOI.isActive = false;
        }
     }
  }

void InitPOI(POI &p)
  {
   p.priceHigh = 0; p.priceLow = 0; p.precisionLevel = 0; p.fuWick = 0;
   p.originTimeframe = g_entryTF; p.refinedTimeframe = g_refinedTF;
   p.type = POI_DEMAND;
   p.c1_lastSellBuyZone = false; p.c2_freeLiquidityIncoming = false;
   p.c3_belowFlipZone = false; p.c4_precisionLeft = false;
   p.isValid = false; p.flipZonePrice = 0; p.feedingCount = 0;
   p.identifiedTime = 0; p.isActive = false;
  }

//+------------------------------------------------------------------+
//| New-bar detection on the entry timeframe                         |
//+------------------------------------------------------------------+
bool IsNewBar()
  {
   datetime t = iTime(g_ms.symbol, g_entryTF, 0);
   if(t != g_lastBarTime)
     {
      g_lastBarTime = t;
      return true;
     }
   return false;
  }

//+------------------------------------------------------------------+
//| Track realised P&L from history for equity guards                |
//+------------------------------------------------------------------+
void UpdatePnLTracking()
  {
   MqlDateTime st; TimeToStruct(TimeCurrent(), st);
   datetime dayStart  = TimeCurrent() - st.hour * 3600 - st.min * 60 - st.sec;
   datetime weekStart = dayStart - ((st.day_of_week + 6) % 7) * 86400;

   if(!HistorySelect(weekStart, TimeCurrent() + 60)) return;

   double dPnl = 0.0, wPnl = 0.0;
   int deals = HistoryDealsTotal();
   for(int i = 0; i < deals; i++)
     {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0) continue;
      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != InpMagic) continue;
      if(HistoryDealGetInteger(ticket, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;

      double profit = HistoryDealGetDouble(ticket, DEAL_PROFIT) +
                      HistoryDealGetDouble(ticket, DEAL_SWAP) +
                      HistoryDealGetDouble(ticket, DEAL_COMMISSION);
      datetime dt = (datetime)HistoryDealGetInteger(ticket, DEAL_TIME);
      wPnl += profit;
      if(dt >= dayStart) dPnl += profit;
     }
   g_dailyPnL  = dPnl;
   g_weeklyPnL = wPnl;
  }

//+------------------------------------------------------------------+
//| OnInit                                                           |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_ms.symbol = _Symbol;
   g_entryTF   = MinutesToTimeframe(InpEntryTF);
   g_refinedTF = MinutesToTimeframe(InpRefinementTF);

   // Risk params
   g_rp.accountBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_rp.riskPct        = InpRiskPct;
   g_rp.maxTotalRisk   = InpMaxTotalRisk;
   g_rp.counterRiskPct = InpCounterRiskPct;
   g_rp.maxPositions   = InpMaxPositions;
   g_rp.hardTPPips     = InpHardTPPips;
   g_rp.goldStopMax    = InpGoldStopMax;

   // Init market state
   for(int i = 0; i < TF_COUNT; i++)
     {
      g_ms.tfStack[i].bias          = BIAS_NEUTRAL;
      g_ms.tfStack[i].currentPhase  = PHASE_1;
      g_ms.tfStack[i].mtPeriod      = CStructuralCascade::TFForIndex(i, InpUseMonthly, InpUseWeekly);
      g_ms.tfStack[i].timeframeLabel = CStructuralCascade::LabelForIndex(i);
      g_ms.tfStack[i].bosStrength   = BOS_IMPULSIVE;
      g_ms.tfStack[i].chochDetected = false;
     }
   g_ms.phase           = PHASE_1;
   g_ms.dailyCycleType  = DCT_UNDETERMINED;
   g_ms.sessionModel    = SM_TWO_SIDED;
   g_ms.hasPOI          = false;
   g_ms.liquidityCount  = 0;
   g_ms.tradeState      = TS_IDLE;
   g_ms.dayStamp        = 0;

   InitPOI(g_ms.activePOI);
   InitTradeRecord(g_activeTrade);
   ResetChecklist(g_chk);

   CExecutionModule::Init(InpMagic);
   CAuditLogger::WriteHeader(InpLogFile);
   CSessionModule::ResetDay(g_ms);

   Print("snXperFX initialised on ", g_ms.symbol,
         " | entryTF=", EnumToString(g_entryTF),
         " refinedTF=", EnumToString(g_refinedTF),
         " | Gold=", (IsGoldSymbol(g_ms.symbol) ? "YES" : "NO"));
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
//| OnDeinit                                                         |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   Print("snXperFX deinitialised. Reason=", reason, " | trades this run=", g_tradeCount);
  }

//+------------------------------------------------------------------+
//| OnTick                                                           |
//+------------------------------------------------------------------+
void OnTick()
  {
   // Real-time monitoring: session H/L stamping, liquidity raids, open mgmt
   CSessionModule::OnTick(g_ms);
   CLiquidityTracker::ScanRaids(g_ms);

   if(g_activeTrade.ticketId != 0)
      CManagementModule::OnBarClose(g_activeTrade, g_ms, InpLogFile);

   // Confirm day type at the end of the algorithm raid window
   if(g_ms.dailyCycleState == DC_ASIA_RANGE_FORMING)
      CSessionModule::ConfirmDayType(g_ms);

   // Bar-close driven analysis on the entry timeframe
   if(IsNewBar())
      OnBar();
  }

//+------------------------------------------------------------------+
//| OnBar — entry-TF bar close analysis pipeline                     |
//+------------------------------------------------------------------+
void OnBar()
  {
   // 1. Daily cycle state
   g_ms.dailyCycleState = CSessionModule::GetCurrentState(g_ms.symbol);

   // 2. Structural cascade (top-down)
   CStructuralCascade::Build(g_ms, InpUseMonthly, InpUseWeekly);

   // 3. Correlated biases
   if(InpEnableCorrelation)
      UpdateCorrelationBiases();

   // 4. Liquidity pool scan (H1+)
   if(g_entryTF >= PERIOD_H1)
      CLiquidityTracker::ScanAndUpdate(g_ms);

   // 5. POI maintenance + validation
   MaintainPOI();

   // 6. Order flow shift detection
   ENUM_OFB_TYPE ofb = OFB_NONE;
   bool fuCandle = false;
   if(g_ms.hasPOI)
     {
      ofb = COFBDetector::CheckShifts(g_ms, g_ms.activePOI.type);
      fuCandle = CPOIEngine::FUCandleDetected(g_ms.symbol, g_refinedTF,
                    g_ms.activePOI.precisionLevel, g_ms.activePOI.type);
     }

   // 7. Phase engine update (phases are OUTPUTS of the engines)
   bool externalOFB = (ofb >= OFB_EXTERNAL);
   bool threeShift  = (ofb == OFB_FINAL);
   CPhaseEngine::Update(g_ms.tfStack[TF_IDX_H4], g_ms, g_ms.symbol,
                        fuCandle, externalOFB, threeShift, false);

   // 8. Correlation filter result
   bool corrOK = true;
   if(g_ms.hasPOI)
      corrOK = CCorrelationFilter::Check(g_ms, g_ms.activePOI.type,
                                         InpEURUSDSymbol, InpEnableCorrelation);

   // 9. Build checklist
   BuildChecklist(ofb, corrOK, fuCandle);

   // Advance trade state toward order-flow shift
   if(threeShift && g_ms.phase == PHASE_3)
      g_ms.tradeState = TS_ORDER_FLOW_SHIFT;

   // 10. Equity guards
   UpdatePnLTracking();
   bool halt = false, reduce = false;
   CRiskModule::CheckEquityGuards(g_rp.accountBalance, g_dailyPnL, g_weeklyPnL,
                                  g_consecLosses, g_lastStopTime,
                                  g_chk.allPass(), halt, reduce);
   g_haltTrading = halt;
   if(reduce) g_rp.riskPct = InpRiskPct * 0.5; else g_rp.riskPct = InpRiskPct;
   if(halt) return;

   // 11. Attempt entry if all gates pass
   if(g_ms.tradeState == TS_ORDER_FLOW_SHIFT && g_activeTrade.ticketId == 0)
     {
      g_rp.accountBalance = AccountInfoDouble(ACCOUNT_BALANCE);
      InitTradeRecord(g_activeTrade);
      if(CExecutionModule::AttemptEntry(g_ms, g_chk, g_rp, g_activeTrade,
                                        InpMagic, InpLogFile))
        {
         g_tradeCount++;
         // Phase advances to expansion once entry executes
         CPhaseEngine::Update(g_ms.tfStack[TF_IDX_H4], g_ms, g_ms.symbol,
                              fuCandle, externalOFB, threeShift, true);
         g_ms.tradeState = TS_OPEN_INITIAL;
        }
      else if(StringLen(g_activeTrade.failureStep) > 0 ||
              StringLen(g_activeTrade.notes) > 0)
        {
         Print("Entry blocked: step=", g_activeTrade.failureStep,
               " notes=", g_activeTrade.notes);
        }
     }

   // Reset trade slot when a position has fully closed
   if(g_activeTrade.ticketId != 0 && !PositionSelectByTicket(g_activeTrade.ticketId))
     {
      if(g_activeTrade.state == TS_CLOSED_LOSS)
        {
         g_consecLosses++;
         g_lastStopTime = TimeCurrent();
        }
      else if(g_activeTrade.state == TS_CLOSED_WIN)
        {
         g_consecLosses = 0;
        }
      InitTradeRecord(g_activeTrade);
      g_ms.tradeState = TS_IDLE;
     }
  }
//+------------------------------------------------------------------+
