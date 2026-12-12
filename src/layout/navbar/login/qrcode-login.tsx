import { Button, addToast, Skeleton } from "@heroui/react";
import { RiFileCopyLine, RiRefreshLine } from "@remixicon/react";
import { useRequest } from "ahooks";
import clx from "classnames";
import { QRCodeCanvas } from "qrcode.react";

import { isIOS } from "@/platform/env";
import { getPassportLoginWebQrcodeGenerate } from "@/service/passport-login-web-qrcode-generate";
import { getPassportLoginWebQrcodePoll } from "@/service/passport-login-web-qrcode-poll";

type QrcodeLoginProps = {
  onClose: () => void;
  updateUserData: (refreshToken?: string) => Promise<void>;
};

const QrcodeLogin = ({ onClose, updateUserData }: QrcodeLoginProps) => {
  const {
    loading: genLoading,
    data: qrcodeData,
    refreshAsync: refreshCode,
  } = useRequest(async () => {
    const data = await getPassportLoginWebQrcodeGenerate();
    return data?.data;
  });

  const { data: pollData, cancel: cancelPoll } = useRequest(
    async () => {
      const res = await getPassportLoginWebQrcodePoll({ qrcode_key: qrcodeData?.qrcode_key as string });

      return res?.data;
    },
    {
      ready: Boolean(qrcodeData?.qrcode_key),
      refreshDeps: [qrcodeData?.qrcode_key],
      pollingInterval: 2000,
      pollingWhenHidden: false,
      onSuccess: async pollData => {
        if (pollData?.code === 0) {
          const { refresh_token } = pollData;

          await updateUserData(refresh_token);

          addToast({ title: "登录成功", color: "success" });
          onClose();
          cancelPoll();
        }

        if (pollData?.code === 86038) {
          cancelPoll();
        }
      },
    },
  );

  const isOvertime = pollData?.code === 86038;
  const isPendingConfirm = pollData?.code === 86090 || pollData?.code === 0;
  const ios = isIOS();

  const handleCopyLoginUrl = async () => {
    if (!qrcodeData?.url) return;
    try {
      await navigator.clipboard.writeText(qrcodeData.url);
      addToast({ title: "已复制登录链接", description: "可在另一台设备或 B 站内打开确认", color: "success" });
    } catch {
      addToast({ title: "复制失败", description: "请长按截图或使用右侧短信验证码登录", color: "warning" });
    }
  };

  return (
    <div className="flex flex-col items-center p-4 sm:p-6">
      <div className="mb-4 text-lg font-medium">扫码登录</div>
      <div className="relative flex h-40 w-40 items-center justify-center overflow-hidden rounded-lg">
        {genLoading || !qrcodeData?.url ? (
          <Skeleton className="rounded-lg">
            <div className="bg-default-300 h-[144px] w-[144px] rounded-lg" />
          </Skeleton>
        ) : (
          <QRCodeCanvas
            value={qrcodeData?.url}
            size={144}
            bgColor="transparent"
            fgColor="currentColor"
            className="text-foreground rounded-md"
          />
        )}
        <div
          className={clx(
            "absolute top-0 right-0 h-full w-full flex-col items-center justify-center bg-black/70 transition",
            {
              hidden: !isOvertime,
              flex: isOvertime,
            },
          )}
        >
          <Button isLoading={genLoading} isIconOnly color="primary" variant="solid" onPress={refreshCode}>
            <RiRefreshLine />
          </Button>
          {isOvertime && <p className="mt-2 text-center text-sm font-bold text-white">二维码已失效，请刷新</p>}
        </div>
      </div>
      <p
        className={clx("text-default-500 dark:text-default-400 mt-2 text-center text-sm", {
          "text-warning-500 dark:text-warning-400": isPendingConfirm,
        })}
      >
        {isPendingConfirm ? "二维码已扫码未确认" : "请使用bilibili手机客户端扫码登录"}
      </p>
      {ios && qrcodeData?.url && (
        <div className="mt-2 flex flex-col items-center gap-1">
          <Button size="sm" variant="flat" startContent={<RiFileCopyLine size={14} />} onPress={handleCopyLoginUrl}>
            复制登录链接
          </Button>
          <p className="text-default-400 text-center text-xs">iOS 本机推荐使用短信验证码登录</p>
        </div>
      )}
    </div>
  );
};

export default QrcodeLogin;
