import React, { useCallback } from "react";

import { Divider, Modal, ModalBody, ModalContent, Tab, Tabs, addToast } from "@heroui/react";
import moment from "moment";

import { useFavoritesStore } from "@/store/favorite";
import { useToken } from "@/store/token";
import { useUser } from "@/store/user";

import CodeLogin from "./code-login";
import PasswordLogin from "./password-login";
import QrcodeLogin from "./qrcode-login";

interface Props {
  isOpen: boolean;
  onOpenChange: (isOpen: boolean) => void;
}

const Login = ({ isOpen, onOpenChange }: Props) => {
  const updateUser = useUser(state => state.updateUser);
  const updateToken = useToken(state => state.updateToken);
  const updateCreatedFavorites = useFavoritesStore(state => state.updateCreatedFavorites);
  const updateCollectedFavorites = useFavoritesStore(state => state.updateCollectedFavorites);

  const onClose = () => onOpenChange(false);

  const updateUserData = useCallback(
    async (refreshToken?: string) => {
      try {
        if (refreshToken) {
          updateToken({
            tokenData: { refresh_token: refreshToken },
            nextCheckRefreshTime: moment().add(2, "days").unix(),
          });
        }

        await updateUser();

        const user = useUser.getState().user;

        if (user?.mid) {
          await Promise.allSettled([updateCreatedFavorites(user.mid), updateCollectedFavorites(user.mid)]);
        }
      } catch {
        addToast({ title: "更新用户信息失败", color: "danger" });
      }
    },
    [updateCollectedFavorites, updateCreatedFavorites, updateToken, updateUser],
  );

  return (
    <Modal
      size="2xl"
      radius="md"
      scrollBehavior="inside"
      isOpen={isOpen}
      isDismissable={false}
      onOpenChange={onOpenChange}
      classNames={{
        base: "mx-3 max-w-[95vw] bg-white/80 dark:bg-background/70 backdrop-blur-2xl backdrop-saturate-150",
      }}
    >
      <ModalContent>
        <ModalBody className="flex-col items-center justify-center gap-6 px-4 py-6 md:flex-row md:gap-8 md:px-6 md:py-8">
          <QrcodeLogin onClose={onClose} updateUserData={updateUserData} />
          <Divider className="h-px w-full md:h-42 md:w-px" orientation="vertical" />
          <div className="w-full md:w-[320px]">
            <Tabs
              aria-label="登录方式"
              classNames={{ cursor: "rounded-medium", tabContent: "text-lg font-medium mb-4" }}
              fullWidth
              size="lg"
              variant="underlined"
            >
              <Tab key="code" title="短信登录">
                <CodeLogin onClose={onClose} updateUserData={updateUserData} />
              </Tab>
              <Tab key="password" title="密码登录">
                <PasswordLogin onClose={onClose} updateUserData={updateUserData} />
              </Tab>
            </Tabs>
          </div>
        </ModalBody>
      </ModalContent>
    </Modal>
  );
};

export default Login;
