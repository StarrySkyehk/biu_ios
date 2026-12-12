import React, { useEffect, useState } from "react";
import { ErrorBoundary } from "react-error-boundary";
import { Outlet, useLocation, useNavigate } from "react-router";

import { Drawer, DrawerBody, DrawerContent } from "@heroui/react";
import {
  RiDiscFill,
  RiDiscLine,
  RiFolderMusicFill,
  RiFolderMusicLine,
  RiNotificationFill,
  RiNotificationLine,
  RiPlayListLine,
  RiSearchFill,
  RiSearchLine,
  RiSettings3Fill,
  RiSettings3Line,
} from "@remixicon/react";
import clx from "classnames";
import log from "electron-log/renderer";

import { useFullScreenCovered } from "@/common/hooks/use-full-screen-covered";
import { useViewport } from "@/common/hooks/use-viewport";
import ConfirmModal from "@/components/confirm-modal";
import Fallback from "@/components/error-fallback";
import FavoritesSelectModal from "@/components/favorites-select-modal";
import FullScreenPlayer from "@/components/full-screen-player";
import ImagePreview from "@/components/image-preview";
import MarqueeLights from "@/components/marquee-lights";
import PlayListDrawer from "@/components/music-playlist-drawer";
import ReleaseNoteModal from "@/components/release-note-modal";
import VideoPagesDownloadSelectModal from "@/components/video-pages-download-select-modal";
import PlayBar from "@/layout/playbar";
import { isIOS } from "@/platform/env";
import { usePlayList } from "@/store/play-list";
import { useSettings } from "@/store/settings";
import { useUser } from "@/store/user";

import Navbar from "./navbar";
import SideNav from "./side";

const Layout = () => {
  const updateUser = useUser(state => state.updateUser);
  const user = useUser(state => state.user);
  const location = useLocation();
  const navigate = useNavigate();
  const playbarCollapsed = useSettings(s => s.playbarCollapsed);
  const init = usePlayList(s => s.init);
  const fullScreenCovered = useFullScreenCovered();
  const { isMobile } = useViewport();
  const [isMobileMenuOpen, setIsMobileMenuOpen] = useState(false);
  const ios = isIOS();

  useEffect(() => {
    updateUser();
    init();
  }, [init]);

  useEffect(() => {
    setIsMobileMenuOpen(false);
  }, [location.pathname, location.search]);

  const mobileTabs = [
    {
      key: "home",
      label: "推荐",
      href: "/",
      icon: RiDiscLine,
      activeIcon: RiDiscFill,
      onPress: () => navigate("/"),
    },
    {
      key: "library",
      label: "歌单",
      icon: RiPlayListLine,
      activeIcon: RiPlayListLine,
      isActive: isMobileMenuOpen || location.pathname.startsWith("/collection/"),
      onPress: () => setIsMobileMenuOpen(true),
    },
    user?.isLogin
      ? {
          key: "feed",
          label: "动态",
          href: "/dynamic-feed",
          icon: RiNotificationLine,
          activeIcon: RiNotificationFill,
          onPress: () => navigate("/dynamic-feed"),
        }
      : {
          key: "search",
          label: "搜索",
          href: "/search",
          icon: RiSearchLine,
          activeIcon: RiSearchFill,
          onPress: () => navigate("/search"),
        },
    {
      key: "local",
      label: "本地",
      href: "/local-music",
      icon: RiFolderMusicLine,
      activeIcon: RiFolderMusicFill,
      onPress: () => navigate("/local-music"),
    },
    {
      key: "settings",
      label: "设置",
      href: "/settings",
      icon: RiSettings3Line,
      activeIcon: RiSettings3Fill,
      onPress: () => navigate("/settings"),
    },
  ];

  const playbarContainerClass = isMobile
    ? playbarCollapsed
      ? "right-3 bottom-[calc(56px+var(--safe-bottom)+8px)]"
      : "inset-x-0 bottom-[calc(56px+var(--safe-bottom)+8px)] px-3"
    : playbarCollapsed
      ? ios
        ? "right-4 bottom-[calc(var(--safe-bottom)+16px)]"
        : "right-4 bottom-4"
      : ios
        ? "inset-x-0 bottom-[var(--safe-bottom)] px-4 pb-4"
        : "inset-x-0 bottom-0 px-4 pb-4";

  return (
    <ErrorBoundary
      FallbackComponent={Fallback}
      resetKeys={[location.pathname]}
      onError={(error, info) => {
        log.error("[ErrorBoundary]", error, info);
      }}
    >
      <div className="flex h-full flex-col">
        <MarqueeLights />
        <div className="flex min-h-0 w-full flex-1">
          {!isMobile && <SideNav />}
          <div className="relative flex min-h-0 min-w-0 flex-1 flex-col">
            {/* 毛玻璃导航栏：absolute 悬浮于内容之上，内容可滚动穿过其下方。
                播放器盖住时只摘掉它的 backdrop-filter（见 Navbar 的 covered），
                元素本身继续绘制 —— 它是窗口的拖拽区之一。 */}
            <div
              className="absolute inset-x-0 top-0 z-40"
              style={{ height: ios ? "calc(4rem + var(--safe-top))" : "4rem" }}
            >
              <Navbar
                covered={fullScreenCovered}
                showMenuButton={isMobile}
                onOpenMobileMenu={() => setIsMobileMenuOpen(true)}
              />
            </div>
            {/* 页面内容与播放栏在抽屉底下完全看不见，动画结束后整棵子树不再参与绘制 */}
            <div
              className={`main-content relative flex min-h-0 flex-1 flex-col overflow-hidden ${
                playbarCollapsed ? "playbar-collapsed" : ""
              } ${fullScreenCovered ? "invisible" : ""}`}
            >
              <div className="min-h-0 flex-1">
                <Outlet />
              </div>
              {/* 统一 wrapper 结构：折叠/展开只切换 class，不改变 DOM 层级，避免 PlayBar 重新挂载导致播放中断 */}
              <div className={`pointer-events-none absolute z-50 ${playbarContainerClass}`}>
                <div className={`pointer-events-auto ${playbarCollapsed ? "inline-block" : "w-full"}`}>
                  <PlayBar />
                </div>
              </div>
              {isMobile && (
                <nav
                  aria-label="底部导航"
                  className="bg-background/85 border-divider/30 absolute inset-x-0 bottom-0 z-45 flex items-center justify-around border-t backdrop-blur-2xl backdrop-saturate-150"
                  style={{
                    height: "calc(56px + var(--safe-bottom))",
                    paddingBottom: "var(--safe-bottom)",
                  }}
                >
                  {mobileTabs.map(tab => {
                    const active = tab.isActive ?? location.pathname === tab.href;
                    const Icon = active ? tab.activeIcon : tab.icon;
                    return (
                      <button
                        key={tab.key}
                        type="button"
                        onClick={tab.onPress}
                        className={clx(
                          "flex flex-1 flex-col items-center justify-center gap-0.5 py-1.5 text-[11px] transition-colors",
                          active ? "text-primary font-medium" : "text-foreground-500",
                        )}
                      >
                        <Icon size={20} />
                        <span>{tab.label}</span>
                      </button>
                    );
                  })}
                </nav>
              )}
            </div>
          </div>
        </div>
      </div>
      {isMobile && (
        <Drawer
          isOpen={isMobileMenuOpen}
          onOpenChange={setIsMobileMenuOpen}
          placement="left"
          size="xs"
          hideCloseButton
          classNames={{
            backdrop: "z-200",
            wrapper: "z-200",
            base: "max-w-[280px]",
          }}
        >
          <DrawerContent className="bg-background/85 backdrop-blur-2xl backdrop-saturate-150">
            <DrawerBody className="p-0">
              <SideNav isMobileDrawer />
            </DrawerBody>
          </DrawerContent>
        </Drawer>
      )}
      <FavoritesSelectModal />
      <ConfirmModal />
      <VideoPagesDownloadSelectModal />
      <ReleaseNoteModal />
      <ImagePreview />
      <PlayListDrawer />
      <FullScreenPlayer />
    </ErrorBoundary>
  );
};

export default Layout;
