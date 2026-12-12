import { Fragment } from "react";
import { useParams } from "react-router";

import { Avatar, Divider, Image, Tooltip } from "@heroui/react";
import { RiAddLine, RiCheckLine, RiFlashlightFill } from "@remixicon/react";

import { UserRelation } from "@/common/constants/relation";
import { formatNumber } from "@/common/utils/number";
import AsyncButton from "@/components/async-button";
import { postRelationModify, UserRelationAction } from "@/service/relation-modify";
import { type RelationStatData } from "@/service/relation-stat";
import { type SpaceAccInfoData } from "@/service/space-wbi-acc-info";
import { useSettings } from "@/store/settings";
import { useUser } from "@/store/user";

interface Props {
  spaceInfo?: SpaceAccInfoData;
  relationStats?: RelationStatData;
  relationWithMe?: number;
  refreshRelation: () => Promise<number>;
}

const SpaceInfo = ({ spaceInfo, relationStats, relationWithMe, refreshRelation }: Props) => {
  const user = useUser(s => s.user);
  const themeMode = useSettings(s => s.themeMode);
  const { id } = useParams();
  const isSelf = user?.mid === Number(id);

  const isFollow = [UserRelation.Followed, UserRelation.MutualFollowed].includes(relationWithMe as UserRelation);

  const stats = [
    {
      title: "关注数",
      value: relationStats?.following,
      hidden: !isSelf,
    },
    {
      title: "粉丝数",
      value: formatNumber(relationStats?.follower),
    },
    {
      title: "等  级",
      value: `Lv${spaceInfo?.level ?? 0}`,
    },
  ].filter(item => !item.hidden);

  const toggleFollow = async () => {
    let act = 0;

    if (isFollow) {
      act = UserRelationAction.Unfollow;
    } else if (relationWithMe === UserRelation.Unfollowed) {
      act = UserRelationAction.Follow;
    } else if (relationWithMe === UserRelation.Blocked) {
      act = UserRelationAction.Unblock;
    }

    const res = await postRelationModify({
      fid: Number(id),
      act,
    });

    if (res?.code === 0) {
      await refreshRelation();
    }
  };

  const isDarkTheme =
    themeMode === "dark" || (themeMode === "system" && window.matchMedia?.("(prefers-color-scheme: dark)").matches);
  const overlayOpacity = isDarkTheme ? 0.5 : 0.3;

  if (relationWithMe === UserRelation.Blocked) {
    return (
      <div className="flex h-[480px] w-full flex-col items-center justify-center space-y-6">
        <Avatar src={spaceInfo?.face} alt={spaceInfo?.name} className="h-[120px] w-[120px] shadow-lg" />
        <p className="text-lg">已拉黑</p>
      </div>
    );
  }

  return (
    <div
      className="flex min-h-[168px] flex-col justify-end gap-4 bg-cover bg-center px-4 py-4 text-white bg-blend-multiply sm:h-[200px] sm:flex-row sm:items-end sm:justify-between sm:gap-0 sm:space-x-8 sm:px-8"
      style={{
        background: `linear-gradient(rgba(0,0,0,${overlayOpacity}), rgba(0,0,0,${overlayOpacity})), url(${spaceInfo?.top_photo_v2?.l_200h_img}) center/cover no-repeat`,
      }}
    >
      <div className="flex min-w-0 grow items-end space-x-3 sm:space-x-4">
        <Avatar
          src={spaceInfo?.face}
          alt={spaceInfo?.name}
          className="h-20 w-20 flex-none shadow-lg sm:h-[140px] sm:w-[140px]"
        />
        <div className="flex min-w-0 flex-1 flex-col space-y-2">
          <div className="flex flex-wrap items-center gap-2">
            <div className="flex items-center space-x-2">
              {Boolean(spaceInfo?.official?.role) && (
                <Tooltip closeDelay={0} content={spaceInfo?.official?.title}>
                  <div className="bg-primary flex h-5 w-5 items-center justify-center rounded-full text-white ring-2 ring-white">
                    <RiFlashlightFill size={12} />
                  </div>
                </Tooltip>
              )}
              <h1 className="text-lg font-semibold drop-shadow-[0_1px_2px_rgba(0,0,0,0.8)] sm:text-xl">
                {spaceInfo?.name}
              </h1>
            </div>
            {Boolean(spaceInfo?.vip?.status) && (
              <Image
                height={24}
                src={spaceInfo?.vip?.label?.img_label_uri_hans_static}
                alt={spaceInfo?.vip?.label?.text}
              />
            )}
          </div>
          <p className="line-clamp-2 text-xs text-white/80 drop-shadow-[0_1px_2px_rgba(0,0,0,0.8)] sm:text-sm">
            {spaceInfo?.sign}
          </p>
        </div>
      </div>
      <div className="flex flex-none flex-wrap items-center gap-3 sm:gap-0 sm:space-x-4">
        {Boolean(user?.isLogin) && !isSelf && (
          <AsyncButton
            variant="shadow"
            color={isFollow ? "success" : "default"}
            startContent={isFollow ? <RiCheckLine size={18} /> : <RiAddLine size={18} />}
            onPress={toggleFollow}
            className="mt-1 sm:mt-2"
          >
            {isFollow ? "已关注" : "关注"}
          </AsyncButton>
        )}
        {user?.isLogin
          ? stats.map((item, idx) => (
              <Fragment key={idx}>
                <div className="flex flex-col items-center justify-center">
                  <span className="text-base font-semibold drop-shadow-[0_1px_2px_rgba(0,0,0,0.8)] sm:text-lg">
                    {item.value}
                  </span>
                  <span className="text-xs whitespace-nowrap text-white/80 drop-shadow-[0_1px_2px_rgba(0,0,0,0.8)] sm:text-sm">
                    {item.title}
                  </span>
                </div>
                {idx !== stats.length - 1 && <Divider orientation="vertical" className="h-4" />}
              </Fragment>
            ))
          : null}
      </div>
    </div>
  );
};

export default SpaceInfo;
