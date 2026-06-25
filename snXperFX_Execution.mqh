//+------------------------------------------------------------------+
//|                                         snXperFX_Execution.mqh    |
//|   snXper FX — Execution + Position Management + Audit Logger     |
//+------------------------------------------------------------------+
#property strict

#ifndef SNXPERFX_EXECUTION_MQH
#define SNXPERFX_EXECUTION_MQH

#include <Trade/Trade.mqh>
#include "snXperFX_Defs.mqh"
#include "snXperFX_Utils.mqh"
#include "snXperFX_Session.mqh"
#include "snXperFX_Risk.mqh"

//+------------------------------------------------------------------+
//| Audit & Logging Module                                           |
//+------------------------------------------------------------------+
class CAuditLogger
  {
public:
   static void WriteHeader(const string file)
     {
      if(FileIsExist(file, FILE_COMMON)) return;
      int h = FileOpen(file, FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_COMMON, ',');
      if(h == INVALID_HANDLE) return;
      FileWrite(h,
                "trade_id","date_time","symbol","direction","lots","risk_pct",
                "entry_price","stop_price","stop_pips","tp1_price","tp2_price",
                "hard_tp_set","exit_price","pnl_pips","pnl_usd","result","entry_type",
                "steps_followed","failure_step","structure_correct","poi_valid",
                "3shift_complete","notes");
      FileClose(h);
     }

   static void Log(const TradeRecord &rec, const string file)
     {
      WriteHeader(file);
      int h = FileOpen(file, FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI | FILE_COMMON, ',');
      if(h == INVALID_HANDLE)
        {
         Print("AuditLogger: cannot open ", file, " err=", GetLastError());
         return;
        }
      FileSeek(h, 0, SEEK_END);

      string result = (rec.pnlUSD > 0 ? "WIN" : (rec.pnlUSD < 0 ? "LOSS" : "BE"));
      FileWrite(h,
                (string)rec.ticketId,
                TimeToString(rec.openTime, TIME_DATE | TIME_MINUTES),
                rec.symbol,
                (rec.direction == 1 ? "LONG" : "SHORT"),
                DoubleToString(rec.lots, 2),
                DoubleToString(rec.riskPct, 2),
                DoubleToString(rec.entryPrice, _Digits),
                DoubleToString(rec.stopLoss, _Digits),
                DoubleToString(rec.stopLossPips, 1),
                DoubleToString(rec.tp1, _Digits),
                DoubleToString(rec.tp2, _Digits),
                (rec.hardTP > 0 ? "TRUE" : "FALSE"),
                DoubleToString(rec.exitPrice, _Digits),
                DoubleToString(rec.pnlPips, 1),
                DoubleToString(rec.pnlUSD, 2),
                result,
                (rec.entryType == ENTRY_REFINED ? "REFINED" : "AGGRESSIVE"),
                (rec.stepsFollowed ? "TRUE" : "FALSE"),
                rec.failureStep,
                (rec.structureCorrect ? "TRUE" : "FALSE"),
                (rec.poiValid ? "TRUE" : "FALSE"),
                (rec.threeShiftComplete ? "TRUE" : "FALSE"),
                rec.notes);
      FileClose(h);
     }
  };

//+------------------------------------------------------------------+
//| Execution Module                                                 |
//+------------------------------------------------------------------+
class CExecutionModule
  {
private:
   static CTrade m_trade;

public:
   static void Init(long magic)
     {
      m_trade.SetExpertMagicNumber(magic);
      m_trade.SetDeviationInPoints(20);
      m_trade.SetTypeFillingBySymbol(_Symbol);
     }

   //--- Stop beyond the FU wick only (NOT the whole POI zone)
   static double ComputeStop(const POI &poi, int direction, bool nearClose, const string symbol)
     {
      double pip          = GetPipSize(symbol);
      double buffer       = pip * 1.5;
      double spreadBuffer = nearClose ? (GOLD_SPREAD_BUFFER_PIPS * pip) : 0.0;
      double anchor       = (poi.fuWick > 0.0 ? poi.fuWick : poi.precisionLevel);

      if(direction == 1)  return anchor - buffer - spreadBuffer; // LONG
      return anchor + buffer + spreadBuffer;                     // SHORT
     }

   static double ComputeTP1(const MarketState &ms, int direction)
     {
      // Prior swing high (buy) / low (sell) on the entry TF
      if(direction == 1)
         return LastSwingHigh(ms.symbol, ms.activePOI.originTimeframe, 2, 60);
      double sl = LastSwingLow(ms.symbol, ms.activePOI.originTimeframe, 2, 60);
      return (sl == DBL_MAX ? 0.0 : sl);
     }

   static double ComputeTP2(const MarketState &ms, int direction)
     {
      // Next external structure on the HTF (H4 external H/L)
      if(direction == 1) return ms.tfStack[TF_IDX_H4].externalHigh;
      return ms.tfStack[TF_IDX_H4].externalLow;
     }

   static double ComputeHardTP(double entryPrice, int direction, double pips, const string symbol)
     {
      double d = pips * GetPipSize(symbol);
      return (direction == 1) ? entryPrice + d : entryPrice - d;
     }

   //--- Main entry attempt — enforces all hard gates from the spec
   static bool AttemptEntry(MarketState &ms, ProcessChecklist &chk, RiskParams &rp,
                            TradeRecord &rec, long magic, const string logFile)
     {
      // Gate 1: Phase must be PHASE_3
      if(ms.phase != PHASE_3)
         return false;

      // Gate 2: All process checklist hard rules pass
      if(!chk.allPass())
        {
         rec.failureStep   = chk.failedStep();
         rec.stepsFollowed = false;
         return false;
        }

      // Gate 3: Daily cycle dead zone
      if(ms.dailyCycleState == DC_SYDNEY_RANGE_BUILDING ||
         ms.dailyCycleState == DC_ALGORITHM_RAID)
        {
         rec.notes += "Blocked: Sydney building/raid dead zone. ";
         return false;
        }

      // Gate 4: No high-impact news within 30 minutes
      if(!chk.step8_noImmediateNews)
         return false;

      // Gate 5: Gold spread buffer window — mandatory hard TP near close
      bool nearClose = CSessionModule::IsNearClose(ms.symbol);

      // ── Direction & entry parameters ───────────────────────────────
      rec.direction = (ms.activePOI.type == POI_DEMAND) ? 1 : -1;
      double entryPrice = ms.activePOI.precisionLevel;
      double stopPrice  = ComputeStop(ms.activePOI, rec.direction, nearClose, ms.symbol);
      double stopPips   = MathAbs(entryPrice - stopPrice) / GetPipSize(ms.symbol);
      if(stopPips <= 0.0)
        {
         rec.notes += "Blocked: invalid stop distance. ";
         return false;
        }

      // Gate 6: refined vs aggressive based on stop size
      double effRiskPct = rp.riskPct;
      if(IsGoldSymbol(ms.symbol) && stopPips > rp.goldStopMax)
        {
         rec.entryType = ENTRY_AGGRESSIVE;
         effRiskPct    = rp.riskPct * 0.5;
        }
      else
        {
         rec.entryType = ENTRY_REFINED;
        }

      // Counter-trend trades capped at counter risk %
      bool counterTrend = (ms.tfStack[TF_IDX_H4].bias != BIAS_NEUTRAL &&
                           (int)ms.tfStack[TF_IDX_H4].bias != rec.direction);
      if(counterTrend)
         effRiskPct = MathMin(effRiskPct, rp.counterRiskPct);

      // ── Position sizing ─────────────────────────────────────────────
      double lots = CRiskModule::ComputeLots(rp.accountBalance, effRiskPct, stopPips, ms.symbol);
      if(lots <= 0.0)
        {
         rec.notes += "Blocked: lot size computed as zero. ";
         return false;
        }

      // Gate 7: total open risk check
      if(!CRiskModule::TotalRiskOK(lots, stopPips, ms.symbol, rp.accountBalance, rp.maxTotalRisk))
        {
         rec.notes += "Blocked: total open risk > max. ";
         return false;
        }

      // Position count cap
      if(CRiskModule::CountOpenPositions(ms.symbol, magic) >= rp.maxPositions)
        {
         rec.notes += "Blocked: max simultaneous positions. ";
         return false;
        }

      // ── Take profits ────────────────────────────────────────────────
      double tp1    = ComputeTP1(ms, rec.direction);
      double tp2    = ComputeTP2(ms, rec.direction);
      double hardTP = nearClose ? ComputeHardTP(entryPrice, rec.direction,
                                                rp.hardTPPips, ms.symbol) : 0.0;

      if(nearClose && hardTP <= 0.0)
        {
         rec.notes += "Blocked: hard TP required near close. ";
         return false;
        }

      // ── Place the order (market, at precision level) ────────────────
      double sendTP = (hardTP > 0.0 ? hardTP : tp1);
      bool   ok     = false;
      if(rec.direction == 1)
         ok = m_trade.Buy(lots, ms.symbol, 0.0, stopPrice, sendTP, "snXperFX");
      else
         ok = m_trade.Sell(lots, ms.symbol, 0.0, stopPrice, sendTP, "snXperFX");

      if(!ok)
        {
         rec.notes += StringFormat("Order failed retcode=%d. ", m_trade.ResultRetcode());
         Print("snXperFX order failed: ", m_trade.ResultRetcodeDescription());
         return false;
        }

      // ── Populate trade record ───────────────────────────────────────
      rec.ticketId          = m_trade.ResultOrder();
      rec.symbol            = ms.symbol;
      rec.entryPrice        = (m_trade.ResultPrice() > 0 ? m_trade.ResultPrice() : entryPrice);
      rec.stopLoss          = stopPrice;
      rec.stopLossPips      = stopPips;
      rec.tp1               = tp1;
      rec.tp2               = tp2;
      rec.hardTP            = hardTP;
      rec.lots              = lots;
      rec.riskPct           = effRiskPct;
      rec.riskUSD           = rp.accountBalance * effRiskPct / 100.0;
      rec.rRatio            = (tp1 > 0.0 ? MathAbs(tp1 - rec.entryPrice) /
                              MathMax(MathAbs(rec.entryPrice - stopPrice), _Point) : 0.0);
      rec.poiUsed           = ms.activePOI;
      rec.state             = TS_OPEN_INITIAL;
      rec.checklist         = chk;
      rec.openTime          = TimeCurrent();
      rec.stepsFollowed     = chk.allPass();
      rec.poiValid          = ms.activePOI.isValid;
      rec.threeShiftComplete = chk.step5_ofb3_final;
      rec.structureCorrect  = true;
      rec.tp1Done           = false;

      ms.tradeState = TS_OPEN_INITIAL;
      CAuditLogger::Log(rec, logFile);
      return true;
     }

   static CTrade* Trade() { return GetPointer(m_trade); }
  };

CTrade CExecutionModule::m_trade;

//+------------------------------------------------------------------+
//| Management Module — runner / break-even / trailing / exits       |
//+------------------------------------------------------------------+
class CManagementModule
  {
public:
   static bool TP1Reached(const TradeRecord &rec, const string symbol)
     {
      if(rec.tp1 <= 0.0) return false;
      double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
      double ask = SymbolInfoDouble(symbol, SYMBOL_ASK);
      if(rec.direction == 1) return (bid >= rec.tp1);
      return (ask <= rec.tp1);
     }

   static bool HTFStructureBrokenAgainst(const TradeRecord &rec, const MarketState &ms)
     {
      double c1 = iClose(ms.symbol, PERIOD_H4, 1);
      if(rec.direction == 1) return (ms.tfStack[TF_IDX_H4].externalLow > 0.0 &&
                                     c1 < ms.tfStack[TF_IDX_H4].externalLow);
      return (ms.tfStack[TF_IDX_H4].externalHigh > 0.0 &&
              c1 > ms.tfStack[TF_IDX_H4].externalHigh);
     }

   static bool StructureShiftsAgainstTrade(const TradeRecord &rec, const MarketState &ms)
     {
      // H1 lower-low against long / higher-high against short
      double l1 = iLow(ms.symbol, PERIOD_H1, 1);
      double l2 = iLow(ms.symbol, PERIOD_H1, 2);
      double h1 = iHigh(ms.symbol, PERIOD_H1, 1);
      double h2 = iHigh(ms.symbol, PERIOD_H1, 2);
      if(rec.direction == 1) return (l1 < l2);
      return (h1 > h2);
     }

   //--- Move stop to entry (break-even)
   static void MoveStopToEntry(TradeRecord &rec)
     {
      if(!PositionSelectByTicket(rec.ticketId)) return;
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double tp   = PositionGetDouble(POSITION_TP);
      CExecutionModule::Trade().PositionModify(rec.ticketId, open, tp);
     }

   //--- Trail stop to last confirmed structural swing
   static void TrailStopToStructure(TradeRecord &rec, const MarketState &ms)
     {
      if(!PositionSelectByTicket(rec.ticketId)) return;
      double curSL = PositionGetDouble(POSITION_SL);
      double tp    = PositionGetDouble(POSITION_TP);
      double pip   = GetPipSize(ms.symbol);

      if(rec.direction == 1)
        {
         double hl = LastSwingLow(ms.symbol, PERIOD_H1, 2, 30);
         if(hl != DBL_MAX && hl - pip > curSL)
            CExecutionModule::Trade().PositionModify(rec.ticketId, hl - pip, tp);
        }
      else
        {
         double lh = LastSwingHigh(ms.symbol, PERIOD_H1, 2, 30);
         if(lh > 0.0 && (curSL == 0.0 || lh + pip < curSL))
            CExecutionModule::Trade().PositionModify(rec.ticketId, lh + pip, tp);
        }
     }

   //--- Widen stop for the gold close window
   static void WidenStopForClose(TradeRecord &rec, double pips, const string symbol)
     {
      if(!PositionSelectByTicket(rec.ticketId)) return;
      double sl  = PositionGetDouble(POSITION_SL);
      double tp  = PositionGetDouble(POSITION_TP);
      double pip = GetPipSize(symbol);
      if(sl <= 0.0) return;
      double newSL = (rec.direction == 1) ? sl - pips * pip : sl + pips * pip;
      CExecutionModule::Trade().PositionModify(rec.ticketId, newSL, tp);
     }

   static void ClosePartial(TradeRecord &rec, double pct, const string symbol)
     {
      if(!PositionSelectByTicket(rec.ticketId)) return;
      double vol     = PositionGetDouble(POSITION_VOLUME);
      double lotStep = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
      if(lotStep <= 0.0) lotStep = 0.01;
      double closeVol = MathFloor((vol * pct / 100.0) / lotStep) * lotStep;
      if(closeVol < SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN)) return;
      CExecutionModule::Trade().PositionClosePartial(rec.ticketId, closeVol);
     }

   static void CloseAll(TradeRecord &rec)
     {
      CExecutionModule::Trade().PositionClose(rec.ticketId);
     }

   //--- Per-bar management of an open record
   static void OnBarClose(TradeRecord &rec, MarketState &ms, const string logFile)
     {
      if(rec.ticketId == 0) return;
      if(!PositionSelectByTicket(rec.ticketId))
        {
         // Position no longer open — finalise the record
         if(rec.state == TS_OPEN_INITIAL || rec.state == TS_OPEN_RUNNER ||
            rec.state == TS_BREAK_EVEN)
           {
            rec.state     = (rec.pnlUSD >= 0 ? TS_CLOSED_WIN : TS_CLOSED_LOSS);
            rec.closeTime = TimeCurrent();
            CAuditLogger::Log(rec, logFile);
           }
         return;
        }

      if(rec.state == TS_OPEN_INITIAL)
        {
         if(TP1Reached(rec, ms.symbol) && !rec.tp1Done)
           {
            ClosePartial(rec, 50.0, ms.symbol);
            MoveStopToEntry(rec);
            rec.tp1Done = true;
            rec.state   = TS_OPEN_RUNNER;
            ms.tradeState = TS_OPEN_RUNNER;
           }
        }

      if(rec.state == TS_OPEN_RUNNER || rec.state == TS_BREAK_EVEN)
        {
         // HARD EXIT: HTF external structure broken against trade
         if(HTFStructureBrokenAgainst(rec, ms))
           {
            CloseAll(rec);
            rec.state     = TS_CLOSED_WIN;
            rec.closeTime = TimeCurrent();
            CAuditLogger::Log(rec, logFile);
            return;
           }

         // Structure shifting against the trade -> tighten by trailing harder
         if(StructureShiftsAgainstTrade(rec, ms))
           {
            TrailStopToStructure(rec, ms);
            rec.state = TS_BREAK_EVEN;
           }
         else
           {
            TrailStopToStructure(rec, ms);
           }

         if(CSessionModule::IsNearClose(ms.symbol))
            WidenStopForClose(rec, GOLD_SPREAD_BUFFER_PIPS, ms.symbol);
        }
     }
  };

#endif // SNXPERFX_EXECUTION_MQH
//+------------------------------------------------------------------+
