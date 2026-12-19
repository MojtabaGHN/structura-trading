export type DrawingTool =
  | 'cursor'
  | 'trendline'
  | 'ray'
  | 'hline'
  | 'vline'
  | 'fib'
  | 'rect'
  | 'brush'
  | 'highlighter'
  | 'arrow'
  | 'text'
  | 'measure';

export interface ChartAnchor {
  logical: number;
  price: number;
}

export interface ChartDrawing {
  id: string;
  tool: Exclude<DrawingTool, 'cursor'>;
  color: string;
  lineWidth: number;
  points: ChartAnchor[];
  text?: string;
}

export interface DrawingHitResult {
  drawingId: string;
  handleIndex: number | null; // 0, 1 for endpoint handle; null for body drag
}

export const DRAWING_COLORS = [
  { id: 'blue', hex: '#2962FF', label: 'Blue' },
  { id: 'emerald', hex: '#089981', label: 'Green' },
  { id: 'red', hex: '#F23645', label: 'Red' },
  { id: 'amber', hex: '#F59E0B', label: 'Amber' },
  { id: 'purple', hex: '#8B5CF6', label: 'Purple' },
  { id: 'slate', hex: '#475569', label: 'Neutral' },
] as const;
