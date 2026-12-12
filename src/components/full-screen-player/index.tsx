import { useEffect, useMemo, useRef, useState } from "react";
import { createPortal } from "react-dom";

import {
  Chip,
  Drawer,
  DrawerBody,
  DrawerContent,
  Image,
  Modal,
  ModalBody,
  ModalContent,
  ModalHeader,
} from "@heroui/react";
import {
  RiArrowDownSLine,
  RiArrowLeftSLine,
  RiArrowRightSLine,
  RiChat3Line,
  RiCloseLine,
  RiListCheck,
  RiPlayList2Line,
  RiSettings3Line,
} from "@remixicon/react";
import { useClickAway } from "ahooks";
import clsx from "classnames";
import { readableColor } from "color2k";
import { useShallow } from "zustand/shallow";

import { Themes } from "@/common/constants/theme";
import { useViewport } from "@/common/hooks/use-viewport";
import { hexToHsl, resolveTheme, isHex } from "@/common/utils/color";
import AudioWaveform from "@/components/audio-waveform";
import Lyrics from "@/components/lyrics";
import UtilityControls from "@/components/lyrics/utility-controls";
import MusicFavButton from "@/components/music-fav-button";
import MusicThumb from "@/components/music-thumb";
import { isIOS } from "@/platform/env";
import { syncIOSTheme } from "@/platform/ios-audio-adapter";
import { useFullScreenPlayerSettings } from "@/store/full-screen-player-settings";
import { useModalStore } from "@/store/modal";
import { usePlayList } from "@/store/play-list";
import { useSettings } from "@/store/settings";
import { useUser } from "@/store/user";

import Empty from "../empty";
import IconButton from "../icon-button";
import WindowAction from "../window-action";
import CommentPanel from "./comment-panel";
import { useGlassmorphism } from "./glassmorphism";
import PageList from "./page-list";
import PlayList from "./play-list";
import PlayerCapsule from "./player-capsule";
import FullScreenProgressBar from "./progress-bar";
import FullScreenPlayerSettingsPanel from "./settings-panel";

const platform = window.electron.getPlatform();

const FullScreenPlayer = () => {
  const isOpen = useModalStore(s => s.isFullScreenPlayerOpen);
  const close = useModalStore(s => s.closeFullScreenPlayer);
  const { playId, list } = usePlayList(
    useShallow(state => ({
      playId: state.playId,
      list: state.list,
    })),
  );
  const user = useUser(s => s.user);
  const primaryColor = useSettings(s => s.primaryColor);
  const themeMode = useSettings(s => s.themeMode);
  const { showLyrics, showSpectrum, showCover, showBlurredBackground, backgroundColor, spectrumColor, lyricsColor } =
    useFullScreenPlayerSettings(
      useShallow(s => ({
        showLyrics: s.showLyrics,
        showSpectrum: s.showSpectrum,
        showCover: s.showCover,
        showBlurredBackground: s.showBlurredBackground,
        backgroundColor: s.backgroundColor,
        spectrumColor: s.spectrumColor,
        lyricsColor: s.lyricsColor,
      })),
    );
  const playItem = list.find(item => item.id === playId);
  const isLocal = playItem?.source === "local";
  const { isMobile, isTablet, isTouchUI } = useViewport();
  const ios = isIOS();

  const [windowWidth, setWindowWidth] = useState(typeof window !== "undefined" ? window.innerWidth : 1000);
  const [windowHeight, setWindowHeight] = useState(typeof window !== "undefined" ? window.innerHeight : 800);
  const [mobileView, setMobileView] = useState<"cover" | "lyrics">("cover");
  const [isPageListOpen, setIsPageListOpen] = useState(false);
  const [isPlayListOpen, setIsPlayListOpen] = useState(false);
  const [isCommentOpen, setIsCommentOpen] = useState(false);
  const [isUiVisible, setIsUiVisible] = useState(false);
  const [isSettingsOpen, setIsSettingsOpen] = useState(false);
  const [isLyricsSearchOpen, setIsLyricsSearchOpen] = useState(false);
  const [isLyricsControlsOpen, setIsLyricsControlsOpen] = useState(false);
  const pageListRef = useRef<HTMLDivElement>(null);
  const playListRef = useRef<HTMLDivElement>(null);
  const commentRef = useRef<HTMLDivElement>(null);
  const hideUiTimeoutRef = useRef<number | null>(null);
  const wasLyricsControlsOpenRef = useRef(false);

  useClickAway(() => {
    if (isPageListOpen) {
      setIsPageListOpen(false);
    }
  }, pageListRef);
  useClickAway(() => {
    if (isPlayListOpen) {
      setIsPlayListOpen(false);
    }
  }, playListRef);
  useClickAway(
    () => {
      // 图片预览打开时，点击预览层不应关闭评论面板
      if (useModalStore.getState().imagePreviewData) return;
      if (isCommentOpen) {
        setIsCommentOpen(false);
      }
    },
    commentRef,
    "mousedown",
  );

  useEffect(() => {
    if (!isOpen) return;

    const handleResize = () => {
      setWindowWidth(window.innerWidth);
      setWindowHeight(window.innerHeight);
    };
    window.addEventListener("resize", handleResize);

    // Initial check
    handleResize();

    return () => window.removeEventListener("resize", handleResize);
  }, [isOpen]);

  useEffect(() => {
    return () => {
      if (hideUiTimeoutRef.current) {
        window.clearTimeout(hideUiTimeoutRef.current);
        hideUiTimeoutRef.current = null;
      }
    };
  }, []);

  useEffect(() => {
    if (isOpen) {
      setIsUiVisible(true);
    }
  }, [isOpen]);

  useEffect(() => {
    if (!isUiVisible && !isTouchUI && isSettingsOpen) {
      setIsSettingsOpen(false);
    }
  }, [isUiVisible, isTouchUI, isSettingsOpen]);

  /**
   * 字号/偏移弹窗打开期间冻结自动隐藏，关闭后恢复普通计时。
   */
  useEffect(() => {
    if (isTouchUI) return;
    const wasOpen = wasLyricsControlsOpenRef.current;
    wasLyricsControlsOpenRef.current = isLyricsControlsOpen;

    if (isLyricsControlsOpen) {
      if (hideUiTimeoutRef.current) {
        window.clearTimeout(hideUiTimeoutRef.current);
        hideUiTimeoutRef.current = null;
      }
      return;
    }

    if (!wasOpen || isSettingsOpen) return;

    if (hideUiTimeoutRef.current) {
      window.clearTimeout(hideUiTimeoutRef.current);
    }
    hideUiTimeoutRef.current = window.setTimeout(() => {
      setIsUiVisible(false);
    }, 3000);
  }, [isLyricsControlsOpen, isSettingsOpen, isTouchUI]);

  const handleMouseEnter = () => {
    if (hideUiTimeoutRef.current) {
      window.clearTimeout(hideUiTimeoutRef.current);
      hideUiTimeoutRef.current = null;
    }
    if (!isUiVisible) {
      setIsUiVisible(true);
    }
  };

  /** 打开评论面板：收起左右侧滑面板 */
  const openComments = () => {
    setIsPageListOpen(false);
    setIsPlayListOpen(false);
    setIsUiVisible(true);
    setIsCommentOpen(true);
  };

  const scheduleHideUi = (delay: number) => {
    if (isTouchUI || isSettingsOpen || isLyricsControlsOpen) return;
    if (hideUiTimeoutRef.current) {
      window.clearTimeout(hideUiTimeoutRef.current);
    }
    hideUiTimeoutRef.current = window.setTimeout(() => {
      setIsUiVisible(false);
    }, delay);
  };

  const handleMouseLeave = () => {
    scheduleHideUi(3000);
  };

  const coverSrc = playItem?.pageCover || playItem?.cover;
  const { effectsProfile, bgLayerA, bgLayerB, activeBgLayer, cssVars, blurredCover } = useGlassmorphism(
    coverSrc,
    primaryColor,
    isOpen,
  );
  /** 换歌交叉淡入时两层各自对应一张预先糊好的小图，渲染路径里没有 filter: blur */
  const blurredA = blurredCover(bgLayerA.coverSrc);
  const blurredB = blurredCover(bgLayerB.coverSrc);

  const computedForegroundHex = useMemo(() => {
    if (showBlurredBackground) return undefined;
    const baseBg =
      backgroundColor && isHex(backgroundColor) ? backgroundColor : Themes[resolveTheme(themeMode)].colors!.background;
    try {
      return readableColor(baseBg as string);
    } catch {
      return undefined;
    }
  }, [backgroundColor, themeMode, showBlurredBackground]);

  const themeVars = useMemo(() => {
    const vars: React.CSSProperties = {
      ...cssVars,
      ["--heroui-primary" as any]: hexToHsl(primaryColor),
      ["--heroui-primary-foreground" as any]: hexToHsl("#ffffff"),
    };
    if (computedForegroundHex) {
      vars["--heroui-foreground" as any] = hexToHsl(computedForegroundHex);
    }
    return vars;
  }, [cssVars, primaryColor, computedForegroundHex]);

  const appTheme = useMemo(() => resolveTheme(themeMode), [themeMode]);

  useEffect(() => {
    if (!ios) return;
    if (isOpen) {
      syncIOSTheme({
        isDark: showBlurredBackground || appTheme === "dark",
        lightContentStatusBar: showBlurredBackground || appTheme === "dark",
      });
    } else {
      syncIOSTheme({
        isDark: appTheme === "dark",
        lightContentStatusBar: appTheme === "dark",
      });
    }
  }, [appTheme, ios, isOpen, showBlurredBackground]);

  if (!playItem) return null;

  const effectiveUiVisible = isTouchUI || isUiVisible;
  const coverSize = isMobile
    ? Math.max(200, Math.min(windowWidth * 0.74, windowHeight * 0.36, 320))
    : isTablet && showLyrics
      ? Math.max(180, Math.min(windowWidth * 0.34, windowHeight * 0.42, 400))
      : Math.max(220, Math.min(windowWidth * 0.42, windowHeight * 0.42, 480));

  const renderBlurredLayerImage = (blurredUrl: string | null, rawUrl?: string) => {
    if (blurredUrl) {
      return (
        <div
          className="absolute inset-0 bg-cover bg-center"
          style={{ backgroundImage: `url(${blurredUrl})`, opacity: 0.92 }}
        />
      );
    }
    if (rawUrl) {
      return (
        <div
          className="absolute inset-0 bg-cover bg-center"
          style={{
            backgroundImage: `url(${rawUrl})`,
            filter: "blur(36px) saturate(1.3)",
            transform: "scale(1.18)",
            opacity: 0.72,
          }}
        />
      );
    }
    return null;
  };

  const showingMobileLyrics = isMobile && !isLocal && showLyrics && (mobileView === "lyrics" || !showCover);

  return (
    <Drawer
      isOpen={isOpen}
      onClose={close}
      placement="bottom"
      size="full"
      backdrop="none"
      radius="none"
      isDismissable={false}
      hideCloseButton
    >
      <DrawerContent
        className={clsx("bg-background text-foreground relative h-full overflow-hidden", {
          dark: showBlurredBackground || appTheme === "dark",
          light: !showBlurredBackground && appTheme === "light",
        })}
        style={{
          ...themeVars,
          cursor: effectiveUiVisible ? "auto" : "none",
        }}
      >
        {onClose =>
          !isOpen ? (
            <Empty />
          ) : (
            <DrawerBody
              className="group/player relative flex flex-col gap-0 overflow-hidden bg-transparent p-0"
              onMouseEnter={handleMouseEnter}
              onMouseLeave={handleMouseLeave}
              onMouseMove={() => {
                if (!isUiVisible) {
                  setIsUiVisible(true);
                }
                scheduleHideUi(3000);
              }}
            >
              {!showBlurredBackground && (
                <div aria-hidden className="absolute inset-0 -z-10" style={{ backgroundColor: backgroundColor }} />
              )}
              {showBlurredBackground && (
                <div aria-hidden className="pointer-events-none absolute inset-0 -z-10 overflow-hidden">
                  <div
                    className="absolute inset-0"
                    style={{
                      opacity: activeBgLayer === "a" ? 1 : 0,
                      visibility: activeBgLayer === "a" ? "visible" : "hidden",
                      transition:
                        activeBgLayer === "a"
                          ? `opacity ${effectsProfile.transitionMs}ms ease, visibility 0s linear 0s`
                          : `opacity ${effectsProfile.transitionMs}ms ease, visibility 0s linear ${effectsProfile.transitionMs}ms`,
                    }}
                  >
                    {renderBlurredLayerImage(blurredA, bgLayerA.coverSrc)}
                    <div className="absolute inset-0" style={{ background: bgLayerA.gradientBackground }} />
                  </div>
                  <div
                    className="absolute inset-0"
                    style={{
                      opacity: activeBgLayer === "b" ? 1 : 0,
                      visibility: activeBgLayer === "b" ? "visible" : "hidden",
                      transition:
                        activeBgLayer === "b"
                          ? `opacity ${effectsProfile.transitionMs}ms ease, visibility 0s linear 0s`
                          : `opacity ${effectsProfile.transitionMs}ms ease, visibility 0s linear ${effectsProfile.transitionMs}ms`,
                    }}
                  >
                    {renderBlurredLayerImage(blurredB, bgLayerB.coverSrc)}
                    <div className="absolute inset-0" style={{ background: bgLayerB.gradientBackground }} />
                  </div>
                </div>
              )}
              <div
                className={`absolute top-0 right-0 left-0 z-20 flex w-full items-center justify-between gap-2 px-3 py-3 transition-opacity duration-200 sm:px-4 sm:py-4 ${effectiveUiVisible ? "opacity-100" : "pointer-events-none opacity-0"}`}
                style={ios ? { paddingTop: "calc(0.75rem + var(--safe-top))" } : undefined}
              >
                <div className="window-no-drag flex min-w-0 items-center space-x-1 rounded-full border border-white/12 bg-black/25 py-1 pr-2 pl-1 shadow-[0_10px_30px_-10px_rgb(0_0_0/0.5)] backdrop-blur-xl sm:space-x-2 sm:pr-3">
                  <IconButton title="关闭弹窗" onPress={onClose} className="text-white">
                    <RiArrowDownSLine size={24} />
                  </IconButton>
                  <h2 className="max-w-[36vw] truncate text-sm font-medium text-white select-none sm:max-w-[40vw] sm:text-base">
                    {playItem.pageTitle || playItem.title}
                  </h2>
                  <IconButton
                    title="设置"
                    tooltip="设置"
                    className="text-white"
                    onPress={() => {
                      if (hideUiTimeoutRef.current) {
                        window.clearTimeout(hideUiTimeoutRef.current);
                        hideUiTimeoutRef.current = null;
                      }
                      setIsUiVisible(true);
                      setIsSettingsOpen(true);
                    }}
                  >
                    <RiSettings3Line size={20} />
                  </IconButton>
                </div>

                {isMobile && !isLocal && showCover && showLyrics && (
                  <div className="flex flex-none items-center rounded-full border border-white/12 bg-black/25 p-0.5 text-xs backdrop-blur-xl">
                    <button
                      type="button"
                      onClick={() => setMobileView("cover")}
                      className={clsx(
                        "rounded-full px-3 py-1 transition-colors",
                        mobileView === "cover" ? "bg-white/25 font-semibold text-white" : "text-white/70",
                      )}
                    >
                      封面
                    </button>
                    <button
                      type="button"
                      onClick={() => setMobileView("lyrics")}
                      className={clsx(
                        "rounded-full px-3 py-1 transition-colors",
                        mobileView === "lyrics" ? "bg-white/25 font-semibold text-white" : "text-white/70",
                      )}
                    >
                      歌词
                    </button>
                  </div>
                )}

                {/* 封面关闭时：播放器胶囊紧贴窗口控制按钮右侧 */}
                <div className="flex items-center gap-2">
                  {!isMobile && !isLocal && !showCover && <PlayerCapsule compact />}
                  {(platform === "linux" || platform === "windows") && (
                    <div className="window-no-drag flex items-center rounded-full border border-white/12 bg-black/25 px-1 backdrop-blur-xl">
                      <WindowAction />
                    </div>
                  )}
                </div>
              </div>

              {isMobile ? (
                <div
                  className="flex h-full w-full flex-col items-center justify-between px-4"
                  style={{
                    paddingTop: ios ? "calc(4.5rem + var(--safe-top))" : "4.5rem",
                    paddingBottom: ios ? "calc(1.25rem + var(--safe-bottom))" : "1.25rem",
                  }}
                >
                  {showingMobileLyrics ? (
                    <div className="min-h-0 w-full flex-1 py-2">
                      <Lyrics
                        color={lyricsColor}
                        centered
                        mobileMode
                        showControls={effectiveUiVisible}
                        onOpenComments={playItem.type === "mv" ? openComments : undefined}
                        onSearchOpenChange={setIsLyricsSearchOpen}
                        onControlsOpenChange={setIsLyricsControlsOpen}
                      />
                    </div>
                  ) : (
                    <div className="flex min-h-0 w-full flex-1 flex-col items-center justify-center gap-4">
                      {!isLocal && showCover && (
                        <div
                          className={clsx(showLyrics && "cursor-pointer")}
                          onClick={() => {
                            if (showLyrics) setMobileView("lyrics");
                          }}
                        >
                          <Image
                            src={coverSrc}
                            radius="lg"
                            className="transition-shadow ease-out"
                            classNames={{
                              wrapper: "pointer-events-none",
                              img: "w-full h-full object-cover select-none pointer-events-none",
                            }}
                            style={{
                              width: coverSize,
                              height: coverSize,
                              boxShadow: `0 24px 70px -28px rgb(var(--glow-rgb) / 0.55), 0 10px 30px -16px rgb(0 0 0 / 0.55)`,
                              transition: `box-shadow ${effectsProfile.transitionMs}ms ease`,
                              aspectRatio: "1 / 1",
                            }}
                          />
                        </div>
                      )}
                      <div className="flex w-full max-w-sm flex-col items-center gap-1 px-2 text-center">
                        <div className="flex max-w-full items-center gap-1.5">
                          <h3 className="truncate text-lg font-bold text-white">
                            {playItem.pageTitle || playItem.title}
                          </h3>
                          {Boolean(playItem.isLossless) && (
                            <Chip size="sm" className="h-5 px-1 text-[10px]">
                              无损
                            </Chip>
                          )}
                          {Boolean(playItem.isDolby) && (
                            <Chip size="sm" className="h-5 px-1 text-[10px]">
                              杜比
                            </Chip>
                          )}
                        </div>
                        <span className="truncate text-sm text-white/70">
                          {isLocal ? "本地音乐" : playItem.ownerName || "未知"}
                        </span>
                      </div>
                      <div className="flex items-center gap-2 rounded-full border border-white/12 bg-black/25 px-3 py-1 backdrop-blur-xl">
                        <IconButton
                          title="播放列表"
                          className="text-white"
                          onPress={() => {
                            setIsPageListOpen(false);
                            setIsPlayListOpen(true);
                          }}
                        >
                          <RiPlayList2Line size={18} />
                        </IconButton>
                        {playItem.hasMultiPart && (
                          <IconButton
                            title="分集列表"
                            className="text-white"
                            onPress={() => {
                              setIsPlayListOpen(false);
                              setIsPageListOpen(true);
                            }}
                          >
                            <RiListCheck size={18} />
                          </IconButton>
                        )}
                        {playItem.type === "mv" && !isLocal && (
                          <IconButton title="评论" className="text-white" onPress={openComments}>
                            <RiChat3Line size={18} />
                          </IconButton>
                        )}
                        {Boolean(user?.isLogin) && !isLocal && (
                          <>
                            <MusicFavButton />
                            <MusicThumb />
                          </>
                        )}
                      </div>
                    </div>
                  )}

                  <div className="flex w-full max-w-md flex-none flex-col items-center gap-3 pt-2">
                    <div className="w-full px-1">
                      <FullScreenProgressBar isDisabled={false} />
                    </div>
                    <PlayerCapsule compact={showingMobileLyrics} />
                  </div>
                </div>
              ) : (
                <div className="flex h-full w-full items-center justify-center">
                  {!isLocal && showCover && (
                    <div
                      className={clsx(
                        "flex h-full w-full items-center px-6 lg:px-12",
                        showLyrics ? "justify-end" : "justify-center",
                      )}
                    >
                      <div className="flex flex-col items-center gap-6">
                        <Image
                          src={coverSrc}
                          radius="lg"
                          className="transition-shadow ease-out"
                          classNames={{
                            wrapper: "pointer-events-none",
                            img: "w-full h-full object-cover select-none pointer-events-none",
                          }}
                          style={{
                            width: coverSize,
                            height: coverSize,
                            boxShadow: `0 28px 90px -35px rgb(var(--glow-rgb) / 0.55), 0 10px 32px -18px rgb(0 0 0 / 0.55)`,
                            transition: `box-shadow ${effectsProfile.transitionMs}ms ease`,
                            aspectRatio: "1 / 1",
                          }}
                        />
                        {/* 封面下方：播放控件胶囊（不自动隐藏） */}
                        <PlayerCapsule />
                      </div>
                    </div>
                  )}

                  {!isLocal && showLyrics && (
                    <div
                      className={clsx(
                        "h-full w-full overflow-hidden py-24 pr-[88px] pl-6 lg:pr-[130px] lg:pl-12",
                        !showCover ? "flex items-center justify-center" : "",
                      )}
                    >
                      <Lyrics
                        color={lyricsColor}
                        centered={!showCover}
                        showControls={effectiveUiVisible}
                        onOpenComments={playItem.type === "mv" ? openComments : undefined}
                        onSearchOpenChange={setIsLyricsSearchOpen}
                        onControlsOpenChange={setIsLyricsControlsOpen}
                      />
                    </div>
                  )}
                </div>
              )}

              {/* 歌词未显示或本地曲目时：常驻工具组（评论 + 音量）仍显示 */}
              {!isMobile && effectiveUiVisible && (!showLyrics || isLocal) && (
                <div className="pointer-events-none absolute inset-0 z-20 flex items-end justify-end px-12 py-24">
                  <div className="pointer-events-auto mr-[2px] mb-[75px]">
                    <UtilityControls onOpenComments={playItem.type === "mv" ? openComments : undefined} />
                  </div>
                </div>
              )}

              {!isMobile &&
                showSpectrum &&
                !isCommentOpen &&
                !isSettingsOpen &&
                !isLyricsSearchOpen &&
                createPortal(
                  <div
                    className="pointer-events-none flex w-full justify-center"
                    style={{
                      position: "fixed",
                      left: 0,
                      right: 0,
                      bottom: ios ? "calc(16px + var(--safe-bottom))" : effectiveUiVisible ? 20 : 8,
                      zIndex: 60,
                      transition: "bottom 300ms ease",
                    }}
                  >
                    <div className="max-w-8xl mx-auto flex w-full justify-center px-6">
                      <AudioWaveform
                        width={Math.min(1400, Math.max(320, Math.round(windowWidth * 0.85)))}
                        height={30}
                        barCount={Math.max(60, Math.min(200, Math.round((windowWidth * 0.85) / 4)))}
                        barColor={spectrumColor || "currentColor"}
                      />
                    </div>
                  </div>,
                  document.body,
                )}

              {/* 底部进度条：贴紧窗口最底部，带辉光（桌面/iPad，iPhone 竖屏使用内嵌进度条） */}
              {!isMobile && (
                <div
                  className={clsx(
                    "absolute inset-x-0 bottom-0 z-40 transition-opacity duration-300 ease-out",
                    effectiveUiVisible ? "pointer-events-auto opacity-100" : "pointer-events-none opacity-0",
                  )}
                  style={ios ? { paddingBottom: "var(--safe-bottom)" } : undefined}
                >
                  <FullScreenProgressBar isDisabled={!effectiveUiVisible} />
                </div>
              )}

              {/* 右侧：分集列表按钮，箭头 < */}
              {!isMobile && effectiveUiVisible && playItem.hasMultiPart && !isPageListOpen && (
                <div className="absolute top-1/2 right-0 z-20 -translate-y-1/2">
                  <IconButton
                    className="h-24 w-6 min-w-0 rounded-l-xl rounded-r-none bg-white/10 px-0 backdrop-blur-md transition-colors hover:bg-white/20"
                    onPress={() => {
                      setIsPlayListOpen(false);
                      setIsPageListOpen(true);
                    }}
                    tooltip="显示分集列表"
                    tooltipProps={{
                      placement: "left",
                    }}
                  >
                    <RiArrowLeftSLine size={24} className="text-white/80" />
                  </IconButton>
                </div>
              )}

              <PageList
                ref={pageListRef}
                className={`absolute top-1/2 right-0 z-30 -translate-y-1/2 rounded-r-none transition-all duration-300 ease-out ${
                  isPageListOpen
                    ? "translate-x-0 opacity-100"
                    : "pointer-events-none invisible translate-x-full opacity-0"
                }`}
                style={{
                  width: "min(86vw, 280px)",
                  height: "min(60vh, 420px)",
                }}
                onClose={() => setIsPageListOpen(false)}
              />

              {/* 左侧：播放列表按钮，箭头 > */}
              {!isMobile && effectiveUiVisible && !isPlayListOpen && (
                <div className="absolute top-1/2 left-0 z-20 -translate-y-1/2">
                  <IconButton
                    className="h-24 w-6 min-w-0 rounded-l-none rounded-r-xl bg-white/10 px-0 backdrop-blur-md transition-colors hover:bg-white/20"
                    onPress={() => {
                      setIsPageListOpen(false);
                      setIsPlayListOpen(true);
                    }}
                    tooltip="显示播放列表"
                    tooltipProps={{
                      placement: "right",
                    }}
                  >
                    <RiArrowRightSLine size={24} className="text-white/80" />
                  </IconButton>
                </div>
              )}

              <PlayList
                ref={playListRef}
                className={`absolute top-1/2 left-0 z-30 -translate-y-1/2 rounded-l-none transition-all duration-300 ease-out ${
                  isPlayListOpen
                    ? "translate-x-0 opacity-100"
                    : "pointer-events-none invisible -translate-x-full opacity-0"
                }`}
                style={{
                  width: "min(88vw, 320px)",
                  height: "min(60vh, 420px)",
                }}
                onClose={() => setIsPlayListOpen(false)}
              />

              {/* 底部：评论面板，从下往上滑出 */}
              <CommentPanel
                ref={commentRef}
                className={`window-no-drag absolute inset-x-0 bottom-0 z-50 transition-all duration-300 ease-out ${
                  isCommentOpen
                    ? "translate-y-0 opacity-100"
                    : "pointer-events-none invisible translate-y-full opacity-0"
                }`}
                style={{
                  height: "min(80vh, 700px)",
                  paddingBottom: ios ? "var(--safe-bottom)" : undefined,
                  borderRadius: "var(--heroui-radius-medium) var(--heroui-radius-medium) 0 0",
                }}
                onClose={() => setIsCommentOpen(false)}
              />

              <Modal
                disableAnimation
                isOpen={isSettingsOpen}
                onOpenChange={setIsSettingsOpen}
                radius="lg"
                size="md"
                placement="center"
                hideCloseButton
                isDismissable
                classNames={{
                  base: "bg-black/25 backdrop-blur-2xl backdrop-saturate-150 border border-white/12 shadow-[0_10px_30px_-10px_rgb(0_0_0/0.5)] mx-3",
                }}
                className="text-white"
                style={{
                  ["--heroui-foreground" as any]: hexToHsl("#ffffff"),
                }}
              >
                <ModalContent>
                  <ModalHeader className="flex-row justify-between gap-4 text-left">
                    <h2 className="text-lg font-semibold">播放器设置</h2>
                    {/* 与播放器内其他玻璃胶囊同一套材质，避免用 HeroUI 默认那个纯黑 X */}
                    <IconButton
                      title="关闭"
                      tooltip="关闭"
                      aria-label="关闭播放器设置"
                      className="size-8 min-w-8 rounded-full border border-white/12! bg-white/10! text-white/80 hover:bg-white/20! hover:text-white!"
                      onPress={() => setIsSettingsOpen(false)}
                    >
                      <RiCloseLine size={18} />
                    </IconButton>
                  </ModalHeader>
                  <ModalBody>
                    <FullScreenPlayerSettingsPanel />
                  </ModalBody>
                </ModalContent>
              </Modal>
            </DrawerBody>
          )
        }
      </DrawerContent>
    </Drawer>
  );
};

export default FullScreenPlayer;
