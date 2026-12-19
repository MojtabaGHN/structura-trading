import React, { useState } from 'react';
import {
  ArrowUpRight,
  Highlighter,
  Lock,
  Magnet,
  Minus,
  MousePointer,
  MoveUpRight,
  Paintbrush,
  Ruler,
  Square,
  Trash2,
  TrendingUp,
  Type,
  Undo2,
  Unlock,
} from 'lucide-react';
import { DRAWING_COLORS, DrawingTool } from '../types/drawings';

interface DrawingToolbarProps {
  activeTool: DrawingTool;
  onSelectTool: (tool: DrawingTool) => void;
  activeColor: string;
  onSelectColor: (color: string) => void;
  lineWidth: number;
  onSelectLineWidth: (w: number) => void;
  magnetSnap: boolean;
  onToggleMagnet: () => void;
  keepDrawingMode: boolean;
  onToggleKeepDrawing: () => void;
  canUndo: boolean;
  onUndo: () => void;
  hasSelection: boolean;
  onDeleteSelected: () => void;
  drawingCount: number;
  onClearAll: () => void;
}

const FibIcon: React.FC<{ className?: string }> = ({ className }) => (
  <svg viewBox="0 0 16 16" fill="none" className={className} stroke="currentColor" strokeWidth="1.5">
    <line x1="2" y1="3" x2="14" y2="3" />
    <line x1="2" y1="6.5" x2="14" y2="6.5" strokeDasharray="2 1.5" />
    <line x1="2" y1="10" x2="14" y2="10" strokeDasharray="2 1.5" />
    <line x1="2" y1="13" x2="14" y2="13" />
  </svg>
);

const VLineIcon: React.FC<{ className?: string }> = ({ className }) => (
  <svg viewBox="0 0 16 16" fill="none" className={className} stroke="currentColor" strokeWidth="1.6">
    <line x1="8" y1="2" x2="8" y2="14" />
    <circle cx="8" cy="8" r="1.6" fill="currentColor" />
  </svg>
);

const TOOL_ITEMS: Array<{
  id: DrawingTool;
  label: string;
  renderIcon: (cls: string) => React.ReactNode;
}> = [
  { id: 'cursor', label: 'انتخاب و جابه‌جایی (Esc)', renderIcon: (c) => <MousePointer className={c} /> },
  { id: 'trendline', label: 'خط روند (Trend Line)', renderIcon: (c) => <TrendingUp className={c} /> },
  { id: 'ray', label: 'پرتو (Ray)', renderIcon: (c) => <MoveUpRight className={c} /> },
  { id: 'hline', label: 'خط افقی (Horizontal Line)', renderIcon: (c) => <Minus className={c} /> },
  { id: 'vline', label: 'خط عمودی (Vertical Line)', renderIcon: (c) => <VLineIcon className={c} /> },
  { id: 'fib', label: 'فیبوناچی اصلاحی (Fib Retracement)', renderIcon: (c) => <FibIcon className={c} /> },
  { id: 'rect', label: 'باکس / ناحیه (Rectangle)', renderIcon: (c) => <Square className={c} /> },
  { id: 'brush', label: 'براش / قلمو (Brush)', renderIcon: (c) => <Paintbrush className={c} /> },
  { id: 'highlighter', label: 'هایلایتر (Highlighter)', renderIcon: (c) => <Highlighter className={c} /> },
  { id: 'arrow', label: 'فلش (Arrow)', renderIcon: (c) => <ArrowUpRight className={c} /> },
  { id: 'text', label: 'متن روی چارت (Text)', renderIcon: (c) => <Type className={c} /> },
  { id: 'measure', label: 'خط‌کش / اندازه‌گیری (Measure)', renderIcon: (c) => <Ruler className={c} /> },
];

export const DrawingToolbar: React.FC<DrawingToolbarProps> = ({
  activeTool,
  onSelectTool,
  activeColor,
  onSelectColor,
  lineWidth,
  onSelectLineWidth,
  magnetSnap,
  onToggleMagnet,
  keepDrawingMode,
  onToggleKeepDrawing,
  canUndo,
  onUndo,
  hasSelection,
  onDeleteSelected,
  drawingCount,
  onClearAll,
}) => {
  const [styleOpen, setStyleOpen] = useState(false);

  return (
    <aside
      aria-label="ابزارهای رسم روی چارت"
      className="relative z-20 w-10 shrink-0 flex flex-col items-center justify-between py-1.5 border-r border-slate-200 dark:border-slate-800 bg-white dark:bg-[#131722] select-none"
    >
      <div className="flex flex-col items-center gap-0.5 w-full px-1 overflow-y-auto no-scrollbar">
        {TOOL_ITEMS.map((item) => {
          const active = activeTool === item.id;
          return (
            <button
              key={item.id}
              type="button"
              onClick={() => onSelectTool(item.id)}
              title={item.label}
              aria-label={item.label}
              className={`w-7 h-7 flex items-center justify-center rounded transition-colors cursor-pointer shrink-0 ${
                active
                  ? 'bg-slate-900 dark:bg-slate-100 text-white dark:text-slate-950'
                  : 'text-slate-600 dark:text-slate-400 hover:bg-slate-100 dark:hover:bg-slate-800 hover:text-slate-950 dark:hover:text-white'
              }`}
            >
              {item.renderIcon('w-3.5 h-3.5')}
            </button>
          );
        })}

        <div className="w-5 h-px bg-slate-200 dark:bg-slate-800 my-1 shrink-0" />

        {/* Color & Stroke Width Trigger */}
        <button
          type="button"
          onClick={() => setStyleOpen((o) => !o)}
          title="رنگ و ضخامت خط"
          aria-label="رنگ و ضخامت خط"
          className="w-7 h-7 flex items-center justify-center rounded hover:bg-slate-100 dark:hover:bg-slate-800 transition-colors cursor-pointer shrink-0"
        >
          <span
            className="w-3.5 h-3.5 rounded-full border border-slate-300 dark:border-slate-600"
            style={{ backgroundColor: activeColor }}
          />
        </button>

        {/* Magnet Snap to OHLC */}
        <button
          type="button"
          onClick={onToggleMagnet}
          title="آهنربای چسبیدن به کندل (Magnet OHLC)"
          aria-label="آهنربای چسبیدن به کندل"
          className={`w-7 h-7 flex items-center justify-center rounded transition-colors cursor-pointer shrink-0 ${
            magnetSnap
              ? 'bg-blue-50 dark:bg-blue-950/60 text-blue-600 dark:text-blue-400'
              : 'text-slate-500 dark:text-slate-400 hover:bg-slate-100 dark:hover:bg-slate-800'
          }`}
        >
          <Magnet className="w-3.5 h-3.5" />
        </button>

        {/* Keep Drawing Mode Lock */}
        <button
          type="button"
          onClick={onToggleKeepDrawing}
          title={keepDrawingMode ? 'قفل ابزار رسم فعال است' : 'فعال ماندن ابزار بعد از هر رسم'}
          aria-label="قفل ماندن در حالت رسم"
          className={`w-7 h-7 flex items-center justify-center rounded transition-colors cursor-pointer shrink-0 ${
            keepDrawingMode
              ? 'bg-blue-50 dark:bg-blue-950/60 text-blue-600 dark:text-blue-400'
              : 'text-slate-500 dark:text-slate-400 hover:bg-slate-100 dark:hover:bg-slate-800'
          }`}
        >
          {keepDrawingMode ? <Lock className="w-3.5 h-3.5" /> : <Unlock className="w-3.5 h-3.5" />}
        </button>

        {/* Undo */}
        <button
          type="button"
          onClick={onUndo}
          disabled={!canUndo}
          title="بازگشت (Ctrl+Z)"
          aria-label="بازگشت به مرحله قبل"
          className="w-7 h-7 flex items-center justify-center rounded text-slate-500 dark:text-slate-400 hover:bg-slate-100 dark:hover:bg-slate-800 disabled:opacity-35 transition-colors cursor-pointer shrink-0"
        >
          <Undo2 className="w-3.5 h-3.5" />
        </button>

        {/* Delete Selected or Clear All */}
        <button
          type="button"
          onClick={hasSelection ? onDeleteSelected : onClearAll}
          disabled={!hasSelection && drawingCount === 0}
          title={hasSelection ? 'حذف رسم انتخاب‌شده (Delete)' : 'پاک کردن همه رسم‌ها'}
          aria-label={hasSelection ? 'حذف رسم انتخاب‌شده' : 'پاک کردن همه رسم‌ها'}
          className={`w-7 h-7 flex items-center justify-center rounded transition-colors cursor-pointer shrink-0 disabled:opacity-35 ${
            hasSelection
              ? 'text-rose-600 dark:text-rose-400 bg-rose-50 dark:bg-rose-950/40'
              : 'text-slate-500 dark:text-slate-400 hover:bg-slate-100 dark:hover:bg-slate-800 hover:text-rose-600'
          }`}
        >
          <Trash2 className="w-3.5 h-3.5" />
        </button>
      </div>

      {/* Popover for Color & Stroke Thickness */}
      {styleOpen && (
        <div className="absolute left-11 top-48 z-30 w-40 p-2.5 rounded-md border border-slate-200 dark:border-slate-700 bg-white dark:bg-slate-900 shadow-md space-y-2.5">
          <div>
            <div className="text-[10px] font-medium text-slate-500 dark:text-slate-400 mb-1.5">
              Color
            </div>
            <div className="flex items-center justify-between gap-1">
              {DRAWING_COLORS.map((c) => (
                <button
                  key={c.id}
                  type="button"
                  title={c.label}
                  onClick={() => {
                    onSelectColor(c.hex);
                    setStyleOpen(false);
                  }}
                  className={`w-5 h-5 rounded-full transition-transform cursor-pointer ${
                    activeColor === c.hex ? 'ring-2 ring-offset-1 ring-slate-900 dark:ring-white scale-110' : ''
                  }`}
                  style={{ backgroundColor: c.hex }}
                />
              ))}
            </div>
          </div>

          <div>
            <div className="text-[10px] font-medium text-slate-500 dark:text-slate-400 mb-1">
              Stroke Width
            </div>
            <div className="grid grid-cols-4 gap-1">
              {[1, 2, 3, 4].map((w) => (
                <button
                  key={w}
                  type="button"
                  onClick={() => {
                    onSelectLineWidth(w);
                    setStyleOpen(false);
                  }}
                  className={`py-1 text-[10px] font-mono rounded border cursor-pointer ${
                    lineWidth === w
                      ? 'border-slate-900 dark:border-slate-200 bg-slate-900 dark:bg-slate-100 text-white dark:text-slate-950'
                      : 'border-slate-200 dark:border-slate-700 text-slate-600 dark:text-slate-300'
                  }`}
                >
                  {w}px
                </button>
              ))}
            </div>
          </div>
        </div>
      )}
    </aside>
  );
};
