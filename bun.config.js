import path from 'path';
import fs from 'fs';

const outdir = path.join(process.cwd(), 'app/assets/builds');

const configs = [
  {
    sourcemap: 'external',
    entrypoints: ['app/javascript/application.ts'],
    outdir,
  },
  // Loaded as a classic blocking script, so it must not leak globals
  {
    entrypoints: ['app/javascript/first_paint.ts'],
    outdir,
    format: 'iife',
    minify: true,
  },
];

const build = async (config) => {
  const result = await Bun.build(config);

  if (!result.success) {
    if (process.argv.includes('--watch')) {
      console.error('Build failed');
      for (const message of result.logs) {
        console.error(message);
      }
      return;
    } else {
      throw new AggregateError(result.logs, 'Build failed');
    }
  }
};

const buildAll = () => Promise.all(configs.map(build));

(async () => {
  await buildAll();

  if (process.argv.includes('--watch')) {
    fs.watch(
      path.join(process.cwd(), 'app/javascript'),
      { recursive: true },
      (eventType, filename) => {
        console.log(`File changed: ${filename}. Rebuilding...`);
        buildAll();
      },
    );
  } else {
    process.exit(0);
  }
})();
