//+------------------------------------------------------------------+
//|                                             snXperFX_Utils.mqh    |
//|              snXper FX — Shared helper functions                 |
//+------------------------------------------------------------------+
#property strict

#ifndef SNXPERFX_UTILS_MQH
#define SNXPERFX_UTILS_MQH

#include "snXperFX_Defs.mqh"

//+------------------------------------------------------------------+
//| Pip size for a symbol (accounts for 3/5-digit brokers)           |
//+------------------------------------------------------------------+
double GetPipSize(const string symbol)
  {
   int    digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   double point  = SymbolInfoDouble(symbol, SYMBOL_POINT);
   if(point <= 0.0)
      point = _Point;
   // 5-digit FX or 3-digit JPY -> a pip is 10 points
   if(digits == 3 || digits == 5)
      return point * 10.0;
   return point;
  }

//+------------------------------------------------------------------+
//| Pip value per lot in account currency                            |
//+------------------------------------------------------------------+
double GetPipValuePerLot(const string symbol)
  {
   double tickValue = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize <= 0.0)
      return 0.0;
   return (tickValue / tickSize) * GetPipSize(symbol);
  }

//+------------------------------------------------------------------+
//| Normalise broker-specific symbol naming                          |
//+------------------------------------------------------------------+
bool IsGoldSymbol(const string symbol)
  {
   string s = symbol;
   StringToUpper(s);
   return (StringFind(s, "XAU") >= 0 || StringFind(s, "GOLD") >= 0);
  }

bool IsJpySymbol(const string symbol)
  {
   string s = symbol;
   StringToUpper(s);
   return (StringFind(s, "JPY") >= 0);
  }

//+------------------------------------------------------------------+
//| GMT hour from a server timestamp (offset-corrected)              |
//+------------------------------------------------------------------+
int GetGMTHour(datetime serverTime)
  {
   datetime gmt = serverTime - (datetime)TimeGMTOffset();
   MqlDateTime st;
   TimeToStruct(gmt, st);
   return st.hour;
  }

//+------------------------------------------------------------------+
//| Day-of-year for day boundary detection                           |
//+------------------------------------------------------------------+
int GetDayStamp(datetime serverTime)
  {
   MqlDateTime st;
   TimeToStruct(serverTime, st);
   return st.year * 1000 + st.day_of_year;
  }

//+------------------------------------------------------------------+
//| Convert input minutes to ENUM_TIMEFRAMES                         |
//+------------------------------------------------------------------+
ENUM_TIMEFRAMES MinutesToTimeframe(int minutes)
  {
   switch(minutes)
     {
      case 1:     return PERIOD_M1;
      case 2:     return PERIOD_M2;
      case 3:     return PERIOD_M3;
      case 5:     return PERIOD_M5;
      case 15:    return PERIOD_M15;
      case 30:    return PERIOD_M30;
      case 60:    return PERIOD_H1;
      case 240:   return PERIOD_H4;
      case 480:   return PERIOD_H8;
      case 1440:  return PERIOD_D1;
      case 10080: return PERIOD_W1;
      case 43200: return PERIOD_MN1;
      default:    return PERIOD_H4;
     }
  }

//+------------------------------------------------------------------+
//| Candle body / wick helpers                                       |
//+------------------------------------------------------------------+
bool IsBullCandle(const string symbol, ENUM_TIMEFRAMES tf, int shift)
  {
   return iClose(symbol, tf, shift) > iOpen(symbol, tf, shift);
  }

bool IsBearCandle(const string symbol, ENUM_TIMEFRAMES tf, int shift)
  {
   return iClose(symbol, tf, shift) < iOpen(symbol, tf, shift);
  }

double CandleBody(const string symbol, ENUM_TIMEFRAMES tf, int shift)
  {
   return MathAbs(iClose(symbol, tf, shift) - iOpen(symbol, tf, shift));
  }

double CandleRange(const string symbol, ENUM_TIMEFRAMES tf, int shift)
  {
   return iHigh(symbol, tf, shift) - iLow(symbol, tf, shift);
  }

//+------------------------------------------------------------------+
//| Swing detection: fractal high/low over a +/- window              |
//+------------------------------------------------------------------+
bool IsSwingHigh(const string symbol, ENUM_TIMEFRAMES tf, int shift, int window)
  {
   double h = iHigh(symbol, tf, shift);
   for(int i = 1; i <= window; i++)
     {
      if(iHigh(symbol, tf, shift + i) > h) return false;
      if(iHigh(symbol, tf, shift - i) > h) return false;
     }
   return true;
  }

bool IsSwingLow(const string symbol, ENUM_TIMEFRAMES tf, int shift, int window)
  {
   double l = iLow(symbol, tf, shift);
   for(int i = 1; i <= window; i++)
     {
      if(iLow(symbol, tf, shift + i) < l) return false;
      if(iLow(symbol, tf, shift - i) < l) return false;
     }
   return true;
  }

//+------------------------------------------------------------------+
//| Most recent confirmed swing high/low prices                      |
//+------------------------------------------------------------------+
double LastSwingHigh(const string symbol, ENUM_TIMEFRAMES tf, int window, int maxLookback)
  {
   for(int s = window + 1; s <= maxLookback; s++)
      if(IsSwingHigh(symbol, tf, s, window))
         return iHigh(symbol, tf, s);
   return 0.0;
  }

double LastSwingLow(const string symbol, ENUM_TIMEFRAMES tf, int window, int maxLookback)
  {
   for(int s = window + 1; s <= maxLookback; s++)
      if(IsSwingLow(symbol, tf, s, window))
         return iLow(symbol, tf, s);
   return DBL_MAX;
  }

#endif // SNXPERFX_UTILS_MQH
//+------------------------------------------------------------------+
