import { build } from 'esbuild';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
await build({
  absWorkingDir: root,
  stdin: {
    resolveDir: root,
    contents: `
      import { analyzeMarketStructure } from './src/engine/marketStructure.ts';
      globalThis.chartHunts = (bars, interval) => {
        const result = analyzeMarketStructure(bars, interval, 'balanced');
        return JSON.stringify(result.breaks.filter(b => !b.bodyConfirmed && b.sweptLevel)
          .map(b => ({ start: b.pivotTime, end: b.breakTime, price: b.level, kind: b.sweptLevel })));
      };
    `,
  },
  bundle: true,
  minify: true,
  target: 'safari16',
  outfile: 'ios/mobite x code app iphone/ChartHunts.js',
});
