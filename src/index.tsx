import { installIOSElectronShim } from "./platform/ios-electron-shim";

installIOSElectronShim();

void import("./bootstrap");
