//+------------------------------------------------------------------+
//|                                         snXperFX_Structure.mqh    |
//|     snXper FX — Module 1 (StructuralCascade) + Module 2 (Phase)  |
//+------------------------------------------------------------------+
#property strict

#ifndef SNXPERFX_STRUCTURE_MQH
#define SNXPERFX_STRUCTURE_MQH

#include "snXperFX_Defs.mqh"
#include "snXperFX_Utils.mqh"

//+------------------------------------------------------------------+
//| Forward declarations resolved by POI/OFB module at link time     |
//+------------------------------------------------------------------+
bool PriceInsidePOIZone(const POI &poi, const string symbol);

//+------------------------------------------------------------------+
//| Module 1 — StructuralCascade                                     |
//| Builds tfStack[] top-down; labels bias, external H/L, BOS events |
//+------------------------------------------------------------------+
class CStructuralCascade
  {
public:
   //--- Returns the cascade index for a timeframe slot
   static ENUM_TIMEFRAMES TFForIndex(int idx, bool useMonthly, bool useWeekly)
     {
      switch(idx)
        {
         case TF_IDX_MONTHLY: return PERIOD_MN1;
         case TF_IDX_WEEKLY:  return PERIOD_W1;
         case TF_IDX_DAILY:   return PERIOD_D1;
         case TF_IDX_H8:      return PERIOD_H8;
         case TF_IDX_H4:      return PERIOD_H4;
         case TF_IDX_H1:      return PERIOD_H1;
         case TF_IDX_M30:     return PERIOD_M30;
         case TF_IDX_M15:     return PERIOD_M15;
         case TF_IDX_M5:      return PERIOD_M5;
         case TF_IDX_M2:      return PERIOD_M2;
         case TF_IDX_M1:      return PERIOD_M1;
         default:             return PERIOD_H4;
        }
     }

   static string LabelForIndex(int idx)
     {
      string labels[TF_COUNT] = {"MN1","W1","D1","H8","H4","H1","M30","M15","M5","M2","M1"};
      if(idx >= 0 && idx < TF_COUNT) return labels[idx];
      return "?";
     }

   //--- Detect BOS for a TF and classify its strength
   static void DetectBOS(const string symbol, TFState &tf)
     {
      int window      = 2;
      int lookback    = 60;
      double extHigh  = LastSwingHigh(symbol, tf.mtPeriod, window, lookback);
      double extLow   = LastSwingLow(symbol, tf.mtPeriod, window, lookback);

      tf.externalHigh = extHigh;
      tf.externalLow  = (extLow == DBL_MAX ? 0.0 : extLow);

      double close1 = iClose(symbol, tf.mtPeriod, 1);
      double high1  = iHigh(symbol, tf.mtPeriod, 1);
      double low1   = iLow(symbol, tf.mtPeriod, 1);

      // Bullish BOS: close above prior external high
      if(extHigh > 0.0 && close1 > extHigh)
        {
         tf.lastBOSPrice = extHigh;
         tf.lastBOSTime  = iTime(symbol, tf.mtPeriod, 1);
         tf.bosStrength  = BOS_IMPULSIVE;
         if(tf.bias == BIAS_BEARISH)
           {
            tf.chochDetected = true;
            tf.chochPrice    = extHigh;
            tf.chochTime     = tf.lastBOSTime;
           }
         tf.bias = BIAS_BULLISH;
        }
      // Bullish wick-only poke (no body confirmation)
      else if(extHigh > 0.0 && high1 > extHigh && close1 <= extHigh)
        {
         tf.bosStrength = BOS_WICK_ONLY;
        }
      // Bearish BOS: close below prior external low
      else if(tf.externalLow > 0.0 && close1 < tf.externalLow)
        {
         tf.lastBOSPrice = tf.externalLow;
         tf.lastBOSTime  = iTime(symbol, tf.mtPeriod, 1);
         tf.bosStrength  = BOS_IMPULSIVE;
         if(tf.bias == BIAS_BULLISH)
           {
            tf.chochDetected = true;
            tf.chochPrice    = tf.externalLow;
            tf.chochTime     = tf.lastBOSTime;
           }
         tf.bias = BIAS_BEARISH;
        }
      // Bearish wick-only poke
      else if(tf.externalLow > 0.0 && low1 < tf.externalLow && close1 >= tf.externalLow)
        {
         tf.bosStrength = BOS_WICK_ONLY;
        }
     }

   //--- Build the full top-down cascade
   static void Build(MarketState &ms, bool useMonthly, bool useWeekly)
     {
      for(int i = 0; i < TF_COUNT; i++)
        {
         if(i == TF_IDX_MONTHLY && !useMonthly) continue;
         if(i == TF_IDX_WEEKLY  && !useWeekly)  continue;

         TFState tf = ms.tfStack[i];
         tf.mtPeriod       = TFForIndex(i, useMonthly, useWeekly);
         tf.timeframeLabel = LabelForIndex(i);

         DetectBOS(ms.symbol, tf);
         ms.tfStack[i] = tf;
        }

      // Top-level structural phase mirrors the configured entry TF
      ms.phase = ms.tfStack[TF_IDX_H4].currentPhase;
     }

   //--- True when an HTF external landmark has been broken against bias
   static bool HTFLandmarkBroken(const string symbol, const TFState &tf)
     {
      double close1 = iClose(symbol, tf.mtPeriod, 1);
      if(tf.bias == BIAS_BULLISH && tf.externalLow > 0.0 && close1 < tf.externalLow)
         return true;
      if(tf.bias == BIAS_BEARISH && tf.externalHigh > 0.0 && close1 > tf.externalHigh)
         return true;
      return false;
     }

   //--- A new external structural high/low has just printed
   static bool NewExternalLandmarkPrinted(const string symbol, const TFState &tf)
     {
      return (tf.bosStrength == BOS_IMPULSIVE &&
              tf.lastBOSTime == iTime(symbol, tf.mtPeriod, 1));
     }
  };

//+------------------------------------------------------------------+
//| Module 2 — PhaseEngine                                           |
//| 5-phase structural state machine (per-TF, fractal)               |
//+------------------------------------------------------------------+
class CPhaseEngine
  {
public:
   //--- Internal corrective leg still building liquidity toward POI
   static bool InternalLiquidityBuilding(const MarketState &ms)
     {
      // Demand: lower lows still forming; Supply: higher highs still forming
      return ms.hasPOI;
     }

   static bool PriceBlowsThroughPOI(const MarketState &ms, const string symbol)
     {
      if(!ms.hasPOI) return false;
      double close1 = iClose(symbol, ms.activePOI.refinedTimeframe, 1);
      if(ms.activePOI.type == POI_DEMAND)
         return (close1 < ms.activePOI.priceLow);   // impulsively below demand
      return (close1 > ms.activePOI.priceHigh);      // impulsively above supply
     }

   static bool PriceRejectsAtFlipZone(const MarketState &ms, const string symbol)
     {
      if(!ms.hasPOI || ms.activePOI.flipZonePrice <= 0.0) return false;
      double tol   = GetPipSize(symbol) * 2.0;
      double price = SymbolInfoDouble(symbol, SYMBOL_BID);
      return (MathAbs(price - ms.activePOI.flipZonePrice) <= tol);
     }

   //--- State machine transition. ofbFinal/fuCandle/threeShift are fed
   //--- by the OFB + POI modules through the function arguments.
   static void Update(TFState &tf, MarketState &ms, const string symbol,
                      bool fuCandle, bool externalOFB, bool threeShiftComplete,
                      bool entryExecuted)
     {
      switch(tf.currentPhase)
        {
         case PHASE_5:
            if(CStructuralCascade::NewExternalLandmarkPrinted(symbol, tf))
               tf.currentPhase = PHASE_1;
            break;

         case PHASE_1:
            if(ms.hasPOI && PriceInsidePOIZone(ms.activePOI, symbol) &&
               InternalLiquidityBuilding(ms))
               tf.currentPhase = PRE_PHASE_2A;
            // HTF landmark broken against bias -> request full re-analysis
            break;

         case PRE_PHASE_2A:
            if(fuCandle && externalOFB)
               tf.currentPhase = PHASE_2;
            else if(PriceBlowsThroughPOI(ms, symbol))
               tf.currentPhase = PHASE_1;
            else if(PriceRejectsAtFlipZone(ms, symbol))
               tf.currentPhase = PHASE_1;
            break;

         case PHASE_2:
            if(threeShiftComplete)
               tf.currentPhase = PHASE_3;
            else if(PriceBlowsThroughPOI(ms, symbol))
               tf.currentPhase = PHASE_1;
            break;

         case PHASE_3:
            if(entryExecuted)
               tf.currentPhase = PHASE_4;
            break;

         case PHASE_4:
            if(CStructuralCascade::NewExternalLandmarkPrinted(symbol, tf))
               tf.currentPhase = PHASE_5;
            break;
        }

      ms.phase = ms.tfStack[TF_IDX_H4].currentPhase;
     }
  };

#endif // SNXPERFX_STRUCTURE_MQH
//+------------------------------------------------------------------+
