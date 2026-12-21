import {
  CommunityPlugin,
  PendingPluginInstall,
  SignInPrompt,
  Track,
  WebSignInOptions
} from '../model/MusicModels';

export type MainTab = 'home' | 'search' | 'library' | 'plugins' | 'settings';

export type DetailKind =
  'none' | 'playlist' | 'album' | 'artist' | 'show' | 'browse' | 'section' | 'liked' | 'savedAlbums' | 'stations' | 'shows';

export interface DetailRoute {
  kind: DetailKind;
  id: string;
  title: string;
  subtitle?: string;
  tracks?: Track[];
}

export interface PluginHostCallbacks {
  onSignInPrompt: (pluginId: string, prompt: SignInPrompt) => void;
  onWebSignIn: (pluginId: string, opts: WebSignInOptions) => Promise<string>;
  onLog: (pluginId: string, level: string, message: string) => void;
  getLanguage: () => 'zh-CN' | 'en';
}

export interface CommunitySearchPage {
  items: CommunityPlugin[];
  total: number;
  more: boolean;
}

export interface PluginLogEntry {
  time: number;
  pluginId: string;
  level: string;
  message: string;
}

export interface SignInModalState {
  visible: boolean;
  pluginId: string;
  pluginName: string;
  qr: string;
  text: string;
  error: string;
  busy: boolean;
}

export interface WebSignInModalState {
  visible: boolean;
  pluginId: string;
  url: string;
  cookiesOf: string;
  until: string[];
  userAgent: string;
  redirectPrefix: string;
}

export interface InstallConfirmState {
  visible: boolean;
  pending: PendingPluginInstall | null;
  installing: boolean;
  error: string;
}

export interface ConfirmModalState {
  visible: boolean;
  title: string;
  message: string;
  confirmLabel: string;
  cancelLabel: string;
  icon: 'trash' | 'signOut' | 'warning';
  destructive: boolean;
  busy: boolean;
  onConfirm: (() => Promise<void> | void) | null;
}
