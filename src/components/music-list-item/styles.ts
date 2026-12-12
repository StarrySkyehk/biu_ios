export const getMusicListItemGrid = (isCompact?: boolean, hidePubTime?: boolean) => {
  return isCompact
    ? hidePubTime
      ? "grid-cols-[28px_minmax(0,1fr)_80px_auto] sm:grid-cols-[auto_1fr_150px_100px_100px_auto]"
      : "grid-cols-[28px_minmax(0,1fr)_80px_auto] sm:grid-cols-[auto_1fr_150px_100px_110px_80px_auto]"
    : hidePubTime
      ? "grid-cols-[28px_minmax(0,1fr)_52px_auto] sm:grid-cols-[auto_1fr_100px_100px_auto]"
      : "grid-cols-[28px_minmax(0,1fr)_52px_auto] sm:grid-cols-[auto_1fr_100px_110px_80px_auto]";
};
