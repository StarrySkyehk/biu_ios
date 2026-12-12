import React, { useState } from "react";

import { Button } from "@heroui/react";
import { RiMenuLine } from "@remixicon/react";
import clx from "classnames";

import { useViewport } from "@/common/hooks/use-viewport";
import { isIOS } from "@/platform/env";
import { useUser } from "@/store/user";

import WindowAction from "../../components/window-action";
import AppUpdateNotify from "./app-update";
import BBPButton from "./bbp-button";
import Dev from "./dev";
import Navigation from "./navigation";
import Search from "./search";
import UserCard from "./user";
import UserFeed from "./user-feed";

const platform = window.electron.getPlatform();

interface LayoutNavbarProps {
  covered?: boolean;
  showMenuButton?: boolean;
  onOpenMobileMenu?: () => void;
}

const LayoutNavbar = ({ covered = false, showMenuButton = false, onOpenMobileMenu }: LayoutNavbarProps) => {
  const user = useUser(s => s.user);
  const { isMobile } = useViewport();
  const [isSearchFocused, setIsSearchFocused] = useState(false);
  const [isUserDropdownOpen, setIsUserDropdownOpen] = useState(false);

  const isNoDrag = isSearchFocused || isUserDropdownOpen;
  const ios = isIOS();

  return (
    <div
      className={clx(
        "flex h-full items-center justify-between gap-2 pr-2 pl-3 sm:pl-4",
        "bg-background/70 border-b border-white/10 dark:border-white/5",
        // 全屏播放器盖住时这层看不见了，但仍要绘制：窗口拖拽区是按绘制块算出来的，
        // 整棵子树 invisible 掉就没有拖拽区（实测窗口拖不动）。省掉的只是那层整屏 backdrop-filter。
        !covered && "backdrop-blur-2xl backdrop-saturate-150",
        {
          "window-drag": !isNoDrag,
          "window-no-drag": isNoDrag,
        },
      )}
      style={
        ios
          ? {
              paddingTop: "var(--safe-top)",
              paddingRight: "calc(var(--safe-right) + 0.5rem)",
            }
          : undefined
      }
    >
      <div className="window-no-drag flex min-w-0 flex-1 items-center justify-start space-x-2">
        {showMenuButton && (
          <Button
            isIconOnly
            variant="light"
            radius="md"
            aria-label="打开菜单"
            onPress={onOpenMobileMenu}
            className="bg-default-400/20 hover:bg-default-400/30 dark:bg-default-500/20 dark:hover:bg-default-500/30 h-[40px] min-h-[40px] w-[40px] min-w-[40px] flex-none"
          >
            <RiMenuLine size={20} />
          </Button>
        )}
        <Navigation />
        <Search onFocusChange={setIsSearchFocused} />
      </div>
      <div className="window-no-drag flex flex-none items-center justify-center gap-0.5 sm:gap-1">
        <UserCard onDropdownOpenChange={setIsUserDropdownOpen} />
        {!ios && <AppUpdateNotify />}
        {!ios && !isMobile && <Dev />}
        <BBPButton />
        {Boolean(user?.isLogin) && <UserFeed />}
        {["linux", "windows"].includes(platform) && <WindowAction />}
      </div>
    </div>
  );
};

export default LayoutNavbar;
