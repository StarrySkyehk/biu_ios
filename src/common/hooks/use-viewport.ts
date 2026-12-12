import { useEffect, useState } from "react";

import { isIOS } from "@/platform/env";

export interface ViewportInfo {
  width: number;
  height: number;
  isMobile: boolean;
  isTablet: boolean;
  isCompactPlaybar: boolean;
  isTouchUI: boolean;
}

function readViewport(): ViewportInfo {
  const width = typeof window !== "undefined" ? window.innerWidth : 1200;
  const height = typeof window !== "undefined" ? window.innerHeight : 800;
  const isMobile = width < 768;
  const isTablet = width >= 768 && width < 1024;
  const isCompactPlaybar = width < 900;
  const isCoarsePointer =
    typeof window !== "undefined" && typeof window.matchMedia === "function"
      ? window.matchMedia("(pointer: coarse)").matches
      : false;
  const isTouchUI = isIOS() || isMobile || isCoarsePointer;

  return {
    width,
    height,
    isMobile,
    isTablet,
    isCompactPlaybar,
    isTouchUI,
  };
}

export function useViewport(): ViewportInfo {
  const [viewport, setViewport] = useState<ViewportInfo>(readViewport);

  useEffect(() => {
    if (typeof window === "undefined") return;

    const handleResize = () => {
      setViewport(readViewport());
    };

    window.addEventListener("resize", handleResize);
    window.addEventListener("orientationchange", handleResize);
    return () => {
      window.removeEventListener("resize", handleResize);
      window.removeEventListener("orientationchange", handleResize);
    };
  }, []);

  return viewport;
}
