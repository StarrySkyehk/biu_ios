import { defineConfig } from "@rsbuild/core";
import { pluginReact } from "@rsbuild/plugin-react";
import { pluginSvgr } from "@rsbuild/plugin-svgr";

const isIOSBuild = process.env.BUILD_TARGET === "ios";

export default defineConfig(async () => {
  const electronPlugins = isIOSBuild ? [] : [(await import("./plugins/rsbuild-plugin-electron")).pluginElectron()];

  return {
    output: {
      distPath: {
        root: "./dist/web",
      },
      // 生产环境相对路径，保证通过 file:// 或内嵌本地静态服务加载时静态资源能正确引用
      assetPrefix: "./",
      cleanDistPath: true,
    },
    performance: {
      removeMomentLocale: true,
    },
    html: {
      template: "./src/index.html",
    },
    resolve: isIOSBuild
      ? {
          alias: {
            "electron-log/renderer": "./src/platform/logger.ts",
          },
        }
      : undefined,
    plugins: [
      pluginReact(),
      pluginSvgr({
        svgrOptions: {
          exportType: "named",
          // Enable SVGO to optimize inline SVGs
          svgo: true,
          svgoConfig: {
            plugins: [
              {
                name: "preset-default",
                params: { overrides: { removeViewBox: false } },
              },
            ],
          },
        },
      }),
      ...electronPlugins,
    ],
    dev: {
      writeToDisk: true,
      lazyCompilation: false,
      cliShortcuts: false,
      // 开发环境相对路径，保证通过 file:// 加载时静态资源能正确引用
      assetPrefix: "./",
    },
    server: {
      port: 5678,
      strictPort: false,
      printUrls: false,
      open: false,
      compress: false,
    },
  };
});
