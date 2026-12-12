import clx from "classnames";

import { useSettings } from "@/store/settings";

import { getMusicListItemGrid } from "./styles";

interface Props {
  className?: string;
  hidePubTime?: boolean;
  timeTitle?: string;
}

const MusicListHeader = ({ className, hidePubTime, timeTitle }: Props) => {
  const displayMode = useSettings(state => state.displayMode);
  const isCompact = displayMode === "compact";

  const gridCols = getMusicListItemGrid(isCompact, hidePubTime);

  return (
    <div
      className={clx(
        "text-default-500 border-divider mb-2 grid w-full items-center gap-2 border-b text-sm sm:gap-4",
        isCompact ? "h-8" : "h-10 px-2",
        gridCols,
        className,
      )}
    >
      <div className="min-w-7 text-center sm:min-w-8">#</div>
      <div className="text-left">标题</div>
      {isCompact && <div className="hidden text-left sm:block">UP</div>}
      <div className="hidden text-right sm:block">播放量</div>
      {!hidePubTime && <div className="hidden text-right sm:block">{timeTitle || "投稿时间"}</div>}
      <div className="text-right">时长</div>
      <div className="w-8" />
    </div>
  );
};

export default MusicListHeader;
