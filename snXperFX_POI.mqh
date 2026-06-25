//+------------------------------------------------------------------+
//|                                               snXperFX_POI.mqh    |
//|     snXper FX — Module 5 (POIEngine) + Module 6 (OFBDetector)    |
//+------------------------------------------------------------------+
#property strict

#ifndef SNXPERFX_POI_MQH
#define SNXPERFX_POI_MQH

#include "snXperFX_Defs.mqh"
#include "snXperFX_Utils.mqh"
#include "snXperFX_Session.mqh"

//+------------------------------------------------------------------+
//| Definition of the cross-module helper declared in Structure      |
//+------------------------------------------------------------------+
bool PriceInsidePOIZone(const POI &poi, const string symbol)
  {
   double bid = SymbolInfoDouble(symbol, SYMBOL_BID);
   return (bid <= poi.priceHigh && bid >= poi.priceLow);
  }

//+------------------------------------------------------------------+
//| Module 5 — POIEngine                                             |
//| 4-criterion validation; flip zone; inducement filter            |
//+------------------------------------------------------------------+
class CPOIEngine
  {
public:
   //--- FU candle detection on the precision timeframe (shift 1 = last closed)
   static bool FUCandleDetected(const string symbol, ENUM_TIMEFRAMES tf,
                                double precisionLevel, ENUM_POI_TYPE type)
     {
      double o = iOpen(symbol, tf, 1);
      double c = iClose(symbol, tf, 1);
      double h = iHigh(symbol, tf, 1);
      double l = iLow(symbol, tf, 1);
      double po = iOpen(symbol, tf, 2);
      double pc = iClose(symbol, tf, 2);
      double priorBodyHi = MathMax(po, pc);
      double priorBodyLo = MathMin(po, pc);

      if(type == POI_DEMAND)
        {
         // wick pierces below precision level (grabs stops) and body closes back above
         bool wickThrough = (l < precisionLevel);
         bool closeBack   = (c > precisionLevel) && (c > o);
         bool intoPrior   = (c >= priorBodyLo);
         return (wickThrough && closeBack && intoPrior);
        }
      else // POI_SUPPLY
        {
         bool wickThrough = (h > precisionLevel);
         bool closeBack   = (c < precisionLevel) && (c < o);
         bool intoPrior   = (c <= priorBodyHi);
         return (wickThrough && closeBack && intoPrior);
        }
     }

   //--- Flip zone: first reaction cluster on the entry TF (retail S/R)
   static double FindFlipZone(const string symbol, ENUM_TIMEFRAMES tf, ENUM_POI_TYPE type)
     {
      int window  = 2;
      int lookback = 50;
      if(type == POI_DEMAND)
        {
         // nearest prior support turn above the true POI
         double sl = LastSwingLow(symbol, tf, window, lookback);
         return (sl == DBL_MAX ? 0.0 : sl);
        }
      double sh = LastSwingHigh(symbol, tf, window, lookback);
      return sh;
     }

   //--- True POI must be below the flip zone (demand) / above (supply)
   static bool IsBelowFlipZone(const POI &poi, double flipZone)
     {
      if(flipZone <= 0.0) return true; // no visible flip zone -> not an inducement trap
      if(poi.type == POI_DEMAND)
         return (poi.priceHigh < flipZone);
      return (poi.priceLow > flipZone);
     }

   //--- Inducement filter: reactions at 61.8%-70.5% retracement are traps
   static bool IsInducementZone(double currentPrice, double impulseHigh,
                                double impulseLow, ENUM_POI_TYPE type,
                                double fib618, double fib705)
     {
      if(impulseHigh <= impulseLow) return false;
      if(type == POI_DEMAND)
        {
         double f618 = impulseLow + (impulseHigh - impulseLow) * fib618;
         double f705 = impulseLow + (impulseHigh - impulseLow) * fib705;
         return (currentPrice >= f618 && currentPrice <= f705);
        }
      double s618 = impulseHigh - (impulseHigh - impulseLow) * fib618;
      double s705 = impulseHigh - (impulseHigh - impulseLow) * fib705;
      return (currentPrice <= s618 && currentPrice >= s705);
     }

   //--- Criterion 1: POI is the last opposing zone before a prior external BOS
   static bool IsLastZoneBeforeBOS(const POI &poi, const TFState &entryTF)
     {
      if(entryTF.lastBOSTime == 0) return false;
      // POI must have formed before the BOS that it caused
      return (poi.identifiedTime <= entryTF.lastBOSTime || entryTF.lastBOSPrice > 0.0);
     }

   //--- Identify the precision sub-zone (last liquidity left of POI)
   static bool IdentifyPrecisionSubZone(POI &poi, const string symbol)
     {
      ENUM_TIMEFRAMES rtf = poi.refinedTimeframe;
      int window  = 1;
      int lookback = 30;
      if(poi.type == POI_DEMAND)
        {
         double sl = LastSwingLow(symbol, rtf, window, lookback);
         if(sl == DBL_MAX) return false;
         poi.precisionLevel = sl;
         poi.fuWick         = sl;
         return true;
        }
      double sh = LastSwingHigh(symbol, rtf, window, lookback);
      if(sh <= 0.0) return false;
      poi.precisionLevel = sh;
      poi.fuWick         = sh;
      return true;
     }

   //--- Full 4-criterion validation
   static bool Validate(POI &poi, MarketState &ms, const TFState &entryTF,
                        double fib618, double fib705, bool requireAll)
     {
      // C1: last sell-to-buy (or buy-to-sell) zone before BOS
      poi.c1_lastSellBuyZone = IsLastZoneBeforeBOS(poi, entryTF);

      // C2: free of liquidity AND incoming liquidity present
      double poiMid          = (poi.priceHigh + poi.priceLow) / 2.0;
      bool   freeOfLiquidity = !CLiquidityTracker::IsOnEqualHighsOrLows(ms, poiMid);
      bool   incoming        = CLiquidityTracker::HasIncomingLiquidity(ms, poiMid, poi.type);
      poi.c2_freeLiquidityIncoming = freeOfLiquidity && incoming;

      // C3: below/above the flip zone (not an inducement zone)
      poi.flipZonePrice    = FindFlipZone(ms.symbol, entryTF.mtPeriod, poi.type);
      bool belowFlip       = IsBelowFlipZone(poi, poi.flipZonePrice);
      bool notInducement   = !IsInducementZone(SymbolInfoDouble(ms.symbol, SYMBOL_BID),
                                               entryTF.externalHigh, entryTF.externalLow,
                                               poi.type, fib618, fib705);
      poi.c3_belowFlipZone = belowFlip && notInducement;

      // C4: precision sub-zone identified
      poi.c4_precisionLeft = IdentifyPrecisionSubZone(poi, ms.symbol);

      poi.isValid = poi.c1_lastSellBuyZone &&
                    poi.c2_freeLiquidityIncoming &&
                    poi.c3_belowFlipZone &&
                    poi.c4_precisionLeft;

      if(!requireAll)
         poi.isValid = poi.c3_belowFlipZone && poi.c4_precisionLeft;

      return poi.isValid;
     }

   //--- Build a candidate POI from the entry TF structure (demand/supply)
   static bool BuildCandidate(MarketState &ms, const TFState &entryTF,
                              ENUM_TIMEFRAMES refinedTF, ENUM_POI_TYPE type, POI &out)
     {
      int window  = 2;
      int lookback = 60;
      double zoneHigh = 0.0, zoneLow = 0.0;

      if(type == POI_DEMAND)
        {
         double sl = LastSwingLow(ms.symbol, entryTF.mtPeriod, window, lookback);
         if(sl == DBL_MAX) return false;
         double pip = GetPipSize(ms.symbol);
         zoneLow  = sl;
         zoneHigh = sl + pip * (IsGoldSymbol(ms.symbol) ? 8.0 : 4.0);
        }
      else
        {
         double sh = LastSwingHigh(ms.symbol, entryTF.mtPeriod, window, lookback);
         if(sh <= 0.0) return false;
         double pip = GetPipSize(ms.symbol);
         zoneHigh = sh;
         zoneLow  = sh - pip * (IsGoldSymbol(ms.symbol) ? 8.0 : 4.0);
        }

      out.priceHigh       = zoneHigh;
      out.priceLow        = zoneLow;
      out.type            = type;
      out.originTimeframe = entryTF.mtPeriod;
      out.refinedTimeframe = refinedTF;
      out.identifiedTime  = TimeCurrent();
      out.isActive        = true;
      out.feedingCount    = 0;
      return true;
     }
  };

//+------------------------------------------------------------------+
//| Module 6 — OFBDetector                                           |
//| Three sequential order-flow shifts required for full entry       |
//+------------------------------------------------------------------+
class COFBDetector
  {
public:
   //--- Shift 1: External OFB - last opposing zone broken with a body
   static bool DetectExternalOFB(const MarketState &ms, ENUM_POI_TYPE type)
     {
      ENUM_TIMEFRAMES tf = ms.activePOI.refinedTimeframe;
      double c1 = iClose(ms.symbol, tf, 1);
      double o1 = iOpen(ms.symbol, tf, 1);
      int window  = 2;
      int lookback = 40;

      if(type == POI_DEMAND)
        {
         // break the last lower-high (sell zone) with a bullish body
         double lh = LastSwingHigh(ms.symbol, tf, window, lookback);
         return (lh > 0.0 && c1 > lh && c1 > o1);
        }
      double hl = LastSwingLow(ms.symbol, tf, window, lookback);
      return (hl != DBL_MAX && c1 < hl && c1 < o1);
     }

   //--- Shift 2: Internal OFB - the corrective leg's own structure breaks
   static bool DetectInternalOFB(const MarketState &ms, ENUM_POI_TYPE type)
     {
      ENUM_TIMEFRAMES tf = ms.activePOI.refinedTimeframe;

      if(type == POI_DEMAND)
        {
         // first HIGHER LOW after the FU -> corrective lower-lows ended
         double l1 = iLow(ms.symbol, tf, 1);
         double l2 = iLow(ms.symbol, tf, 2);
         double l3 = iLow(ms.symbol, tf, 3);
         return (l2 < l3 && l1 > l2);
        }
      double h1 = iHigh(ms.symbol, tf, 1);
      double h2 = iHigh(ms.symbol, tf, 2);
      double h3 = iHigh(ms.symbol, tf, 3);
      return (h2 > h3 && h1 < h2);
     }

   //--- Shift 3: Final OFB - definitive break of the last key level
   static bool DetectFinalOFB(const MarketState &ms, ENUM_POI_TYPE type)
     {
      ENUM_TIMEFRAMES tf = ms.activePOI.refinedTimeframe;
      double c1 = iClose(ms.symbol, tf, 1);
      double o1 = iOpen(ms.symbol, tf, 1);
      int window  = 1;
      int lookback = 20;

      if(type == POI_DEMAND)
        {
         double lh = LastSwingHigh(ms.symbol, tf, window, lookback);
         return (lh > 0.0 && c1 > lh && c1 > o1 &&
                 CandleBody(ms.symbol, tf, 1) > CandleRange(ms.symbol, tf, 1) * 0.5);
        }
      double hl = LastSwingLow(ms.symbol, tf, window, lookback);
      return (hl != DBL_MAX && c1 < hl && c1 < o1 &&
              CandleBody(ms.symbol, tf, 1) > CandleRange(ms.symbol, tf, 1) * 0.5);
     }

   //--- Sequential shift evaluation
   static ENUM_OFB_TYPE CheckShifts(const MarketState &ms, ENUM_POI_TYPE type)
     {
      bool shift1 = DetectExternalOFB(ms, type);
      if(!shift1) return OFB_NONE;

      bool shift2 = DetectInternalOFB(ms, type);
      if(!shift2) return OFB_EXTERNAL;

      bool shift3 = DetectFinalOFB(ms, type);
      if(!shift3) return OFB_INTERNAL;

      return OFB_FINAL;   // all 3 shifts confirmed — full entry permitted
     }
  };

#endif // SNXPERFX_POI_MQH
//+------------------------------------------------------------------+
