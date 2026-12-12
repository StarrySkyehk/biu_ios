const iosLogger = {
  error: (...args: unknown[]) => console.error("[biu]", ...args),
  warn: (...args: unknown[]) => console.warn("[biu]", ...args),
  info: (...args: unknown[]) => console.info("[biu]", ...args),
  debug: (...args: unknown[]) => console.debug("[biu]", ...args),
  verbose: (...args: unknown[]) => console.debug("[biu]", ...args),
  log: (...args: unknown[]) => console.log("[biu]", ...args),
};

export default iosLogger;
