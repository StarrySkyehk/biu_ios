import { useEffect, useState } from "react";

import { Button, Chip, Tab, Tabs, Tooltip } from "@heroui/react";
import { RiDeleteBinLine, RiExternalLinkLine, RiFolderLine } from "@remixicon/react";
import { filesize } from "filesize";

import { formatMillisecond } from "@/common/utils/time";
import { openBiliVideoLink } from "@/common/utils/url";
import Empty from "@/components/empty";
import Image from "@/components/image";
import ScrollContainer from "@/components/scroll-container";
import { isIOS } from "@/platform/env";
import { useSettings } from "@/store/settings";

import DownloadActions from "./actions";
import DownloadProgress from "./progress";

const gridCols = "grid-cols-[minmax(0,1fr)_auto] md:grid-cols-[1fr_200px_110px_150px_120px]";

const DownloadList = () => {
  const downloadPath = useSettings(s => s.downloadPath);
  const [downloadList, setDownloadList] = useState<MediaDownloadTask[]>([]);
  const [fileType, setFileType] = useState<string>("all");
  const ios = isIOS();

  useEffect(() => {
    const initList = async () => {
      const list = await window.electron.getMediaDownloadTaskList();
      if (list.length) {
        setDownloadList(list);
      }
    };

    initList();

    const removeListener = window.electron.syncMediaDownloadTaskList(payload => {
      if (payload?.type === "full") {
        setDownloadList(payload.data as MediaDownloadTask[]);
      } else if (payload?.type === "update") {
        setDownloadList(prev => {
          const updateTasks = payload.data;
          return prev.map(item => {
            const updateTask = updateTasks.find(t => t.id === item.id);
            return updateTask ? { ...item, ...updateTask } : item;
          });
        });
      }
    });

    return () => {
      removeListener();
    };
  }, []);

  const clearDownloadList = async () => {
    await window.electron.clearMediaDownloadTaskList();
  };

  const openDownloadDir = async () => {
    await window.electron.openDirectory(downloadPath);
  };

  const getFileQuality = (item: MediaDownloadTask) => {
    if (item.outputFileType === "video") {
      return item.videoResolution
        ? `${item.videoResolution}${item.videoFrameRate ? `@${item.videoFrameRate}` : ""}`
        : "";
    }

    if (item.audioCodecs === "flac") {
      return "flac";
    }

    if (item.audioCodecs?.includes("ec-3")) {
      return "杜比音频";
    }

    if (item.audioBandwidth) {
      return `${Math.round(item.audioBandwidth / 1000)} kbps`;
    }

    return "";
  };

  const filteredList = downloadList.filter(item => fileType === "all" || item.outputFileType === fileType);

  return (
    <ScrollContainer enableBackToTop className="h-full w-full px-4">
      <div className="mb-2">
        <div className="mb-2 flex items-center justify-between gap-2">
          <h1>下载记录</h1>
          <Button
            variant="flat"
            size="sm"
            className="max-w-[50vw] truncate"
            startContent={<RiFolderLine size={18} className="shrink-0" />}
            onPress={openDownloadDir}
          >
            <span className="truncate">{ios ? "BiuMusic" : downloadPath}</span>
          </Button>
        </div>
        <div className="flex items-center justify-between">
          <Tabs
            variant="solid"
            radius="md"
            classNames={{
              tabList: "bg-default-200/80 dark:bg-default-100/10 shadow-xs",
              cursor: "rounded-medium",
            }}
            selectedKey={fileType}
            onSelectionChange={v => {
              setFileType(v as string);
            }}
          >
            <Tab key="all" title="全部" />
            <Tab key="audio" title="音频" />
            <Tab key="video" title="视频" />
          </Tabs>
          {Boolean(filteredList.length) && (
            <Tooltip content="清空记录" closeDelay={0}>
              <Button isIconOnly variant="flat" onPress={clearDownloadList}>
                <RiDeleteBinLine size={18} />
              </Button>
            </Tooltip>
          )}
        </div>
      </div>

      <div className="w-full">
        <div
          className={`text-default-500 border-default-100 grid h-10 w-full items-center gap-4 border-b px-2 text-sm ${gridCols}`}
        >
          <div className="text-left">文件</div>
          <div className="hidden text-center md:block">状态</div>
          <div className="hidden text-center md:block">大小</div>
          <div className="hidden text-center md:block">下载时间</div>
          <div className="text-center">操作</div>
        </div>

        {filteredList.length === 0 ? (
          <Empty />
        ) : (
          filteredList.map(item => {
            const quality = getFileQuality(item);

            return (
              <div
                key={item.id}
                className={`hover:bg-content1 grid w-full items-center gap-3 px-2 py-2 transition-colors md:gap-4 ${gridCols}`}
              >
                <div className="flex min-w-0 items-center space-x-2">
                  <Image radius="md" src={item.cover} width={48} height={48} className="mr-2 flex-none object-cover" />
                  <div className="flex min-w-0 flex-1 flex-col items-start space-y-1 overflow-hidden">
                    <div
                      className="group flex max-w-full min-w-0 cursor-pointer items-center space-x-1 hover:underline"
                      onClick={() =>
                        openBiliVideoLink({
                          type: item.sid ? "audio" : "mv",
                          bvid: item.bvid,
                          sid: item.sid,
                        })
                      }
                    >
                      <span className="min-w-0 flex-auto truncate">{item.title}</span>
                      <RiExternalLinkLine className="w-0 flex-none group-hover:w-[16px]" />
                    </div>
                    <div className="flex flex-wrap items-center gap-1.5">
                      {Boolean(quality) && (
                        <Chip size="sm" radius="sm" variant="flat">
                          {quality}
                        </Chip>
                      )}
                      {Boolean(item.totalBytes) && (
                        <span className="text-foreground-500 text-xs md:hidden">{filesize(item.totalBytes!)}</span>
                      )}
                    </div>
                    <div className="w-full md:hidden">
                      <DownloadProgress data={item} />
                    </div>
                  </div>
                </div>
                <div className="hidden md:block">
                  <DownloadProgress data={item} />
                </div>
                <div className="text-foreground-500 hidden text-center text-sm md:block">
                  {item.totalBytes ? filesize(item.totalBytes) : "-"}
                </div>
                <div className="text-foreground-500 hidden text-center text-xs md:block">
                  {item.createdTime ? formatMillisecond(item.createdTime) : "-"}
                </div>
                <div className="flex items-center justify-center">
                  <DownloadActions data={item} />
                </div>
              </div>
            );
          })
        )}
      </div>
    </ScrollContainer>
  );
};

export default DownloadList;
