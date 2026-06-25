//+------------------------------------------------------------------+
//|                                           snXperFX_Session.mqh    |
//|     snXper FX — Module 3 (SessionModule) + Module 4 (Liquidity)  |
//+------------------------------------------------------------------+
#property strict

#ifndef SNXPERFX_SESSION_MQH
#define SNXPERFX_SESSION_MQH

#include "snXperFX_Defs.mqh"
#include "snXperFX_Utils.mqh"

//+------------------------------------------------------------------+
//| Module 3 — SessionModule                                         |
//| Tracks daily cycle state; stamps Sydney/Asia/London H/L          |
//+------------------------------------------------------------------+
class CSessionModule
  {
public:
   //--- Daily cycle state from GMT hour
   static ENUM_DAILY_CYCLE_STATE GetCurrentState(const string symbol)
     {
      int  gmtHour = GetGMTHour(TimeCurrent());
      bool isGold  = IsGoldSymbol(symbol);

      if(gmtHour == 23 && isGold)         return DC_SYDNEY_RANGE_BUILDING;
      if(gmtHour == 0)                    return DC_ALGORITHM_RAID;
      if(gmtHour >= 1 && gmtHour < 3)     return DC_ASIA_RANGE_FORMING;
      if(gmtHour >= 3 && gmtHour < 5)     return DC_ASIA_EXPANSION;
      if(gmtHour >= 5 && gmtHour < 7)     return DC_FRANKFURT_RAID;
      if(gmtHour >= 7 && gmtHour < 12)    return DC_LONDON_OPEN;
      if(gmtHour >= 12 && gmtHour < 13)   return DC_NY_CROSS_RAID;
      if(gmtHour >= 13 && gmtHour < 17)   return DC_EXPANSION;
      if(gmtHour >= 17 && gmtHour < 21)   return DC_LATE_SESSION;
      if(gmtHour >= 21)                   return DC_DAILY_CLOSE;

      return DC_SYDNEY_RANGE_BUILDING;
     }

   //--- Reset per-day session levels at the daily boundary
   static void ResetDay(MarketState &ms)
     {
      ms.sydneyHigh     = 0.0;  ms.sydneyLow = 0.0;
      ms.asiaHigh       = 0.0;  ms.asiaLow   = 0.0;
      ms.londonHigh     = 0.0;  ms.londonLow = 0.0;
      ms.tHigh          = 0.0;  ms.tLow      = 0.0;
      ms.dailyCycleType = DCT_UNDETERMINED;
      ms.tldPrinted     = false;
      ms.thdPrinted     = false;
      ms.dailyOpenPrice = SymbolInfoDouble(ms.symbol, SYMBOL_BID);
      ms.trueHighOfDay  = SymbolInfoDouble(ms.symbol, SYMBOL_BID);
      ms.trueLowOfDay   = SymbolInfoDouble(ms.symbol, SYMBOL_BID);
     }

   //--- Real-time session H/L stamping
   static void OnTick(MarketState &ms)
     {
      double bid = SymbolInfoDouble(ms.symbol, SYMBOL_BID);
      if(bid <= 0.0) return;

      // Day boundary check
      int stamp = GetDayStamp(TimeCurrent());
      if(ms.dayStamp != (datetime)stamp)
        {
         ms.dayStamp = (datetime)stamp;
         ResetDay(ms);
        }

      ENUM_DAILY_CYCLE_STATE s = GetCurrentState(ms.symbol);
      ms.dailyCycleState = s;

      if(s == DC_SYDNEY_RANGE_BUILDING)
        {
         if(bid > ms.sydneyHigh)                    ms.sydneyHigh = bid;
         if(bid < ms.sydneyLow || ms.sydneyLow == 0) ms.sydneyLow = bid;
        }

      if(s == DC_ASIA_RANGE_FORMING || s == DC_ASIA_EXPANSION)
        {
         if(bid > ms.asiaHigh)                  ms.asiaHigh = bid;
         if(bid < ms.asiaLow || ms.asiaLow == 0) ms.asiaLow = bid;
         if(GetGMTHour(TimeCurrent()) == ALG_ASIA_T_HIGH_HOUR)
            ms.tHigh = MathMax(ms.tHigh, bid);
        }

      if(s == DC_LONDON_OPEN)
        {
         if(bid > ms.londonHigh)                    ms.londonHigh = bid;
         if(bid < ms.londonLow || ms.londonLow == 0) ms.londonLow = bid;
        }

      // Track true H/L of day continuously
      if(bid > ms.trueHighOfDay) ms.trueHighOfDay = bid;
      if(bid < ms.trueLowOfDay || ms.trueLowOfDay == 0) ms.trueLowOfDay = bid;

      // NY Cross: confirm TLD / THD
      if(s == DC_NY_CROSS_RAID)
        {
         if(ms.dailyCycleType == DCT_BULLISH && bid <= ms.londonLow && ms.londonLow > 0)
            ms.tldPrinted = true;
         if(ms.dailyCycleType == DCT_BEARISH && bid >= ms.londonHigh && ms.londonHigh > 0)
            ms.thdPrinted = true;
        }
     }

   //--- Determine day type from the Sydney raid (call at end of raid window)
   static void ConfirmDayType(MarketState &ms)
     {
      if(ms.dailyCycleType != DCT_UNDETERMINED) return;
      double bid = SymbolInfoDouble(ms.symbol, SYMBOL_BID);

      bool sydLowRaided  = (ms.sydneyLow  > 0 && bid < ms.sydneyLow);
      bool sydHighRaided = (ms.sydneyHigh > 0 && bid > ms.sydneyHigh);

      if(sydLowRaided)       ms.dailyCycleType = DCT_BULLISH;
      else if(sydHighRaided) ms.dailyCycleType = DCT_BEARISH;
      // else: ONE_SIDED model; confirm later at London close
     }

   //--- Dead zone: no new entries while Sydney range building / raid pending
   static bool IsDeadZone(const string symbol)
     {
      bool isGold  = IsGoldSymbol(symbol);
      int  gmtHour = GetGMTHour(TimeCurrent());
      return ((isGold && gmtHour == 23) || gmtHour == 0);
     }

   //--- Near daily close (gold spread widening window)
   static bool IsNearClose(const string symbol)
     {
      int gmtHour = GetGMTHour(TimeCurrent());
      return (gmtHour >= ALG_DAILY_CLOSE_HOUR);
     }
  };

//+------------------------------------------------------------------+
//| Module 4 — LiquidityTracker                                      |
//| Identifies / marks LiquidityPool objects; flags raids            |
//+------------------------------------------------------------------+
class CLiquidityTracker
  {
public:
   //--- Add or update a session-based pool
   static void UpsertPool(MarketState &ms, ENUM_LIQUIDITY_TYPE type,
                          double price, const string label)
     {
      if(price <= 0.0) return;

      for(int i = 0; i < ms.liquidityCount; i++)
        {
         if(ms.liquidityMap[i].type == type)
           {
            ms.liquidityMap[i].price = price;
            ms.liquidityMap[i].label = label;
            return;
           }
        }

      if(ms.liquidityCount >= MAX_LIQUIDITY_POOLS) return;

      LiquidityPool p;
      p.price           = price;
      p.type            = type;
      p.createdTime     = TimeCurrent();
      p.pipDisplacement = 0.0;
      p.estimatedLots   = 0.0;
      p.isGrabbed       = false;
      p.raidTime        = 0;
      p.label           = label;
      ms.liquidityMap[ms.liquidityCount] = p;
      ms.liquidityCount++;
     }

   //--- Equal highs / equal lows scan within tolerance
   static void ScanEqualHighsLows(MarketState &ms, ENUM_TIMEFRAMES tf)
     {
      double tol     = GetPipSize(ms.symbol) * 2.0;
      int    lookback = 40;

      for(int i = 2; i < lookback; i++)
        {
         double h1 = iHigh(ms.symbol, tf, i);
         for(int j = i + 1; j < lookback; j++)
           {
            if(MathAbs(h1 - iHigh(ms.symbol, tf, j)) <= tol)
              {
               UpsertPool(ms, LIQ_EQUAL_HIGHS, h1, "EQH");
               break;
              }
           }
        }
      for(int i = 2; i < lookback; i++)
        {
         double l1 = iLow(ms.symbol, tf, i);
         for(int j = i + 1; j < lookback; j++)
           {
            if(MathAbs(l1 - iLow(ms.symbol, tf, j)) <= tol)
              {
               UpsertPool(ms, LIQ_EQUAL_LOWS, l1, "EQL");
               break;
              }
           }
        }
     }

   //--- Round-number pools (psychological levels)
   static void ScanRoundNumbers(MarketState &ms)
     {
      double bid  = SymbolInfoDouble(ms.symbol, SYMBOL_BID);
      double step = IsGoldSymbol(ms.symbol) ? 20.0 : (IsJpySymbol(ms.symbol) ? 1.0 : 0.01);
      if(step <= 0.0 || bid <= 0.0) return;
      double below = MathFloor(bid / step) * step;
      double above = below + step;
      UpsertPool(ms, LIQ_ROUND_NUMBER, below, "RN-");
      UpsertPool(ms, LIQ_ROUND_NUMBER, above, "RN+");
     }

   //--- Quantify a pool's reaction size
   static void Quantify(LiquidityPool &pool, double pipReaction)
     {
      pool.pipDisplacement = pipReaction;
      pool.estimatedLots   = pipReaction * 100000.0;
     }

   //--- Has price raided this pool level
   static bool IsPoolRaided(const LiquidityPool &pool, const string symbol)
     {
      double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
      bool highSide = (pool.type == LIQ_EQUAL_HIGHS || pool.type == LIQ_ASIA_HIGH ||
                       pool.type == LIQ_SYDNEY_HIGH || pool.type == LIQ_LONDON_HIGH ||
                       pool.type == LIQ_PREV_DAY_HIGH || pool.type == LIQ_WEEK_HIGH ||
                       pool.type == LIQ_TRENDLINE_HIGH);
      if(highSide) return (bid > pool.price);
      bool lowSide = (pool.type == LIQ_EQUAL_LOWS || pool.type == LIQ_ASIA_LOW ||
                      pool.type == LIQ_SYDNEY_LOW || pool.type == LIQ_LONDON_LOW ||
                      pool.type == LIQ_PREV_DAY_LOW || pool.type == LIQ_WEEK_LOW ||
                      pool.type == LIQ_TRENDLINE_LOW);
      if(lowSide) return (bid < pool.price);
      return false;
     }

   //--- Full scan + update (call on H1+ bar close)
   static void ScanAndUpdate(MarketState &ms)
     {
      UpsertPool(ms, LIQ_SYDNEY_HIGH, ms.sydneyHigh, "SydH");
      UpsertPool(ms, LIQ_SYDNEY_LOW,  ms.sydneyLow,  "SydL");
      UpsertPool(ms, LIQ_ASIA_HIGH,   ms.asiaHigh,   "AsiaH");
      UpsertPool(ms, LIQ_ASIA_LOW,    ms.asiaLow,    "AsiaL");
      UpsertPool(ms, LIQ_LONDON_HIGH, ms.londonHigh, "LonH");
      UpsertPool(ms, LIQ_LONDON_LOW,  ms.londonLow,  "LonL");

      // Previous day / week landmarks
      UpsertPool(ms, LIQ_PREV_DAY_HIGH, iHigh(ms.symbol, PERIOD_D1, 1), "PDH");
      UpsertPool(ms, LIQ_PREV_DAY_LOW,  iLow(ms.symbol, PERIOD_D1, 1),  "PDL");
      UpsertPool(ms, LIQ_WEEK_HIGH,     iHigh(ms.symbol, PERIOD_W1, 1), "PWH");
      UpsertPool(ms, LIQ_WEEK_LOW,      iLow(ms.symbol, PERIOD_W1, 1),  "PWL");

      ScanEqualHighsLows(ms, PERIOD_H1);
      ScanEqualHighsLows(ms, PERIOD_M30);
      ScanRoundNumbers(ms);

      ScanRaids(ms);
     }

   //--- Mark raided pools (tick-level safe)
   static void ScanRaids(MarketState &ms)
     {
      for(int i = 0; i < ms.liquidityCount; i++)
        {
         if(!ms.liquidityMap[i].isGrabbed && IsPoolRaided(ms.liquidityMap[i], ms.symbol))
           {
            ms.liquidityMap[i].isGrabbed = true;
            ms.liquidityMap[i].raidTime  = TimeCurrent();
           }
        }
     }

   //--- Is there unraided incoming liquidity between price and a target POI?
   static bool HasIncomingLiquidity(const MarketState &ms, double poiPrice, ENUM_POI_TYPE type)
     {
      double bid = SymbolInfoDouble(ms.symbol, SYMBOL_BID);
      for(int i = 0; i < ms.liquidityCount; i++)
        {
         LiquidityPool p = ms.liquidityMap[i];
         if(p.isGrabbed) continue;
         if(type == POI_DEMAND)
           {
            // demand fuel = lows sitting between current price and POI (below price, above POI)
            if(p.price < bid && p.price > poiPrice &&
               (p.type == LIQ_EQUAL_LOWS || p.type == LIQ_TRENDLINE_LOW))
               return true;
           }
         else
           {
            if(p.price > bid && p.price < poiPrice &&
               (p.type == LIQ_EQUAL_HIGHS || p.type == LIQ_TRENDLINE_HIGH))
               return true;
           }
        }
      return false;
     }

   //--- Is a price level sitting on a stop cluster (equal highs/lows)?
   static bool IsOnEqualHighsOrLows(const MarketState &ms, double price)
     {
      double tol = GetPipSize(ms.symbol) * 2.0;
      for(int i = 0; i < ms.liquidityCount; i++)
        {
         LiquidityPool p = ms.liquidityMap[i];
         if((p.type == LIQ_EQUAL_HIGHS || p.type == LIQ_EQUAL_LOWS) &&
            MathAbs(p.price - price) <= tol)
            return true;
        }
      return false;
     }
  };

#endif // SNXPERFX_SESSION_MQH
//+------------------------------------------------------------------+
