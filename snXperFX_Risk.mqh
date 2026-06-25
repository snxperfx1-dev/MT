//+------------------------------------------------------------------+
//|                                              snXperFX_Risk.mqh    |
//|   snXper FX — Module 7 (RiskModule) + Module 8 (CorrelationFilter)|
//+------------------------------------------------------------------+
#property strict

#ifndef SNXPERFX_RISK_MQH
#define SNXPERFX_RISK_MQH

#include "snXperFX_Defs.mqh"
#include "snXperFX_Utils.mqh"

//+------------------------------------------------------------------+
//| Module 7 — RiskModule                                            |
//+------------------------------------------------------------------+
class CRiskModule
  {
public:
   //--- Position sizing: lots = (account x risk%) / (stopPips x pipValue)
   static double ComputeLots(double accountBalance, double riskPct,
                             double stopPips, const string symbol)
     {
      double pipValue = GetPipValuePerLot(symbol);
      if(pipValue <= 0.0 || stopPips <= 0.0) return 0.0;

      double riskUSD = accountBalance * (riskPct / 100.0);
      double rawLots = riskUSD / (stopPips * pipValue);

      // Clamp to broker volume constraints
      double minLot  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
      double maxLot  = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
      double lotStep = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
      if(lotStep <= 0.0) lotStep = 0.01;

      double lots = MathFloor(rawLots / lotStep) * lotStep;
      if(lots < minLot) lots = minLot;
      if(maxLot > 0.0 && lots > maxLot) lots = maxLot;
      return lots;
     }

   //--- Risk % represented by a given lot/stop combination
   static double ComputeRiskPct(double lots, double stopPips, const string symbol,
                                double accountBalance)
     {
      double pipValue = GetPipValuePerLot(symbol);
      if(accountBalance <= 0.0) return 0.0;
      double riskUSD = lots * stopPips * pipValue;
      return (riskUSD / accountBalance) * 100.0;
     }

   //--- Sum of risk % across all currently open positions
   static double GetTotalOpenRiskPct(double accountBalance)
     {
      double total = 0.0;
      int positions = PositionsTotal();
      for(int i = 0; i < positions; i++)
        {
         ulong ticket = PositionGetTicket(i);
         if(ticket == 0) continue;
         if(!PositionSelectByTicket(ticket)) continue;

         string sym   = PositionGetString(POSITION_SYMBOL);
         double open  = PositionGetDouble(POSITION_PRICE_OPEN);
         double sl    = PositionGetDouble(POSITION_SL);
         double vol   = PositionGetDouble(POSITION_VOLUME);
         if(sl <= 0.0) continue;
         double stopPips = MathAbs(open - sl) / GetPipSize(sym);
         total += ComputeRiskPct(vol, stopPips, sym, accountBalance);
        }
      return total;
     }

   //--- Will adding this position keep total open risk within cap?
   static bool TotalRiskOK(double newLots, double newStopPips, const string symbol,
                           double accountBalance, double maxTotalRisk)
     {
      double existing = GetTotalOpenRiskPct(accountBalance);
      double added    = ComputeRiskPct(newLots, newStopPips, symbol, accountBalance);
      return (existing + added) <= maxTotalRisk;
     }

   //--- Equity protection guards
   static void CheckEquityGuards(double accountBalance, double dailyPnL, double weeklyPnL,
                                 int consecutiveLosses, datetime lastStopTime,
                                 bool checklistCompleted, bool &haltTrading,
                                 bool &reduceSizing)
     {
      haltTrading  = false;
      reduceSizing = false;

      if(dailyPnL <= -(accountBalance * DAILY_LOSS_LIMIT_PCT / 100.0))
        {
         haltTrading = true;
         Print("DAILY LOSS LIMIT HIT. Session halted. Review checklist.");
         return;
        }

      if(consecutiveLosses >= 3)
        {
         haltTrading = true;
         Print("3 CONSECUTIVE STOPS at same POI. Do NOT re-enter. Re-assess structure.");
         return;
        }

      if(lastStopTime > 0 && (TimeCurrent() - lastStopTime) < 600 && !checklistCompleted)
        {
         haltTrading = true;
         Print("REVENGE TRADE BLOCKED. Complete full ProcessChecklist first.");
         return;
        }

      if(weeklyPnL <= -(accountBalance * WEEKLY_LOSS_LIMIT_PCT / 100.0))
        {
         reduceSizing = true;
         Print("WEEKLY LOSS LIMIT. Sizing reduced to 50% until 2 profitable days.");
        }
     }

   //--- Count open positions belonging to this EA / symbol
   static int CountOpenPositions(const string symbol, long magic)
     {
      int n = 0;
      int positions = PositionsTotal();
      for(int i = 0; i < positions; i++)
        {
         ulong ticket = PositionGetTicket(i);
         if(ticket == 0) continue;
         if(!PositionSelectByTicket(ticket)) continue;
         if(PositionGetString(POSITION_SYMBOL) == symbol &&
            PositionGetInteger(POSITION_MAGIC) == magic)
            n++;
        }
      return n;
     }
  };

//+------------------------------------------------------------------+
//| Module 8 — CorrelationFilter                                     |
//| DXY / EURUSD / US30 / Yen basket confluence                      |
//+------------------------------------------------------------------+
class CCorrelationFilter
  {
public:
   //--- Resolve external structure status for EURUSD (proxy for gold)
   static bool EURUSDAtExternalStructure(const string eurusdSymbol)
     {
      double extHigh = LastSwingHigh(eurusdSymbol, PERIOD_H4, 2, 60);
      double extLow  = LastSwingLow(eurusdSymbol, PERIOD_H4, 2, 60);
      double bid     = SymbolInfoDouble(eurusdSymbol, SYMBOL_BID);
      if(bid <= 0.0) return true; // unavailable -> don't block
      double tol = GetPipSize(eurusdSymbol) * 10.0;
      bool nearHigh = (extHigh > 0.0   && MathAbs(bid - extHigh) <= tol);
      bool nearLow  = (extLow  != DBL_MAX && MathAbs(bid - extLow)  <= tol);
      return (nearHigh || nearLow);
     }

   //--- Full correlation check; returns false to BLOCK the trade
   static bool Check(const MarketState &ms, ENUM_POI_TYPE direction,
                     const string eurusdSymbol, bool enabled)
     {
      if(!enabled) return true;

      // DXY: dollar-weakness trades (gold/EUR buys) need DXY bearish
      ENUM_BIAS dxyReq = (direction == POI_DEMAND) ? BIAS_BEARISH : BIAS_BULLISH;
      if(ms.dxyBias != BIAS_NEUTRAL && ms.dxyBias == (ENUM_BIAS)(-dxyReq))
        {
         Print("CORRELATION BLOCKED: DXY contradicts trade direction.");
         return false;
        }

      // EURUSD: must stabilise at external structure before gold rips
      if(IsGoldSymbol(ms.symbol))
        {
         if(ms.eurusdBias == BIAS_BEARISH && direction == POI_DEMAND)
           {
            if(!EURUSDAtExternalStructure(eurusdSymbol))
              {
               Print("EURUSD not stabilised. Wait for EUR external structure.");
               return false;
              }
           }
        }

      // Yen basket: do not short a yen pair into a bearish (long-biased) basket
      if(IsJpySymbol(ms.symbol))
        {
         if(ms.yenBasketBias == BIAS_BEARISH && direction == POI_SUPPLY)
           {
            Print("YEN BASKET BEARISH. Yen shorts against institutional flow.");
            return false;
           }
        }

      // US30: soft advisory only (caution, no hard block)
      if(ms.us30Bias == BIAS_BULLISH && direction == POI_SUPPLY && IsJpySymbol(ms.symbol))
         Print("US30 bullish (Yen weak). Yen pair shorts require extra caution.");

      return true;
     }

   //--- Derive a quick bias for a correlated instrument from H4 structure
   static ENUM_BIAS DeriveBias(const string symbol)
     {
      if(symbol == "" || !SymbolSelect(symbol, true)) return BIAS_NEUTRAL;
      double extHigh = LastSwingHigh(symbol, PERIOD_H4, 2, 60);
      double extLow  = LastSwingLow(symbol, PERIOD_H4, 2, 60);
      double c1      = iClose(symbol, PERIOD_H4, 1);
      if(c1 <= 0.0) return BIAS_NEUTRAL;
      if(extHigh > 0.0 && c1 > extHigh) return BIAS_BULLISH;
      if(extLow != DBL_MAX && c1 < extLow) return BIAS_BEARISH;
      return BIAS_NEUTRAL;
     }
  };

#endif // SNXPERFX_RISK_MQH
//+------------------------------------------------------------------+
