# vphone on Intel (x86_64) macOS (QEMU + reims-vgpu)

Intel Mac (x86_64 macOS) 上で、Apple Silicon 版 `vphone` と同じく **VPhoneLaunchpad.app / `vphone-launchpad-cli`** から仮想 iPhone を簡単に作成・起動・管理するためのセットアップガイドです。

## 特徴 / Features

- **VPhoneLaunchpad 完全統合**: `VPhone.bundle/Contents/MacOS/vphone-vm` を QEMU + `reims-vgpu` (Metal) ランタイムへ透過的に接続し、Apple Silicon 版と同じ GUI (`VPhoneLaunchpad.app`) および CLI (`vphone-launchpad-cli`) でマルチデバイス管理が可能。
- **ネイティブ 3x 描画 (`1179x2556@60`)**: Apple 独自フォーマット (`XR10` `550..=555`, 2-plane `RGB8`/`YCbCr`, `ASTC`) のソフトウェアデコード＋高速 LUT エンコード／書き戻しに対応。
- **高速コールドブート (約 1〜2 分) & スムーズ動作**: `trimmed` サービスプロファイル (`com.apple.weatherd` 許可)、`cache=unsafe`、6 GiB `tmpfs` (`/private/tmp/vphone-shm`) により大幅高速化。
- **パッケージ環境 (Irisin / Sileo / RootHide)**: `vphoned` の `bootstrap.install` (`roothide`) + `bootstrap.packages` に対応。

---

## クイックインストール / Quick Install

### 1. VPhoneLaunchpad の導入

先に [Lakr233/vphone-cli](https://github.com/Lakr233/vphone-cli) のリリースから `VPhoneLaunchpad.app`、`vphone-launchpad-cli`、および対応する `VPhone.bundle` を導入しておきます。

### 2. ワンコマンド導入（QEMU + reims-vgpu + Launchpad 連携）

```bash
git clone -b qemu-macos-x86_64 https://github.com/tqmane/vphone-cli.git ~/vphone-dev/vphone-cli
bash ~/vphone-dev/vphone-cli/scripts/qemu-macos/install.sh
```

動作確認のみ行う場合:

```bash
bash ~/vphone-dev/vphone-cli/scripts/qemu-macos/install.sh --check
```

---

## デバイス管理 / Device Management

導入後は Apple Silicon 版と同じコマンド／GUI で複数デバイスを管理できます:

```bash
# デバイス一覧
vphone-launchpad-cli vm list

# 起動・停止
vphone-launchpad-cli vm start iphone
vphone-launchpad-cli vm stop iphone

# ゲスト状態確認・制御（推奨設定: 高速化＋壁紙／ウィジェット用 TCG ウォッチドッグ緩和）
vphone-launchpad-cli guest rpc iphone device.info
vphone-launchpad-cli guest rpc iphone services.profile.apply '{"profile":"trimmed","allow":["com.apple.weatherd"],"force":true}'
vphone-launchpad-cli guest rpc iphone display.auto_lock.set '{"seconds":0}'
vphone-launchpad-cli guest rpc iphone settings.set '{"domain":"com.apple.SpringBoard","key":"FBLaunchWatchdogScale","value":6.0}'
vphone-launchpad-cli guest rpc iphone settings.set '{"domain":"com.apple.SpringBoard","key":"FBLaunchWatchdogFirstPartyScale","value":6.0}'
vphone-launchpad-cli guest rpc iphone settings.set '{"domain":"com.apple.SpringBoard","key":"FBLaunchWatchdogResumeScale","value":6.0}'
vphone-launchpad-cli guest rpc iphone settings.set '{"domain":"com.apple.SpringBoard","key":"FBLaunchWatchdogScaleOverride","value":6.0}'
```

> **Tip**: QEMU TCG 上では初回起動時の `MTLCompilerService` シェーダコンパイルが FrontBoard 標準の 10 秒 `scene-create` ウォッチドッグ（`0x8BADF00D`）を超えることがあるため、`FBLaunchWatchdogScale = 6.0`（60秒）を設定すると壁紙（`MercuryPosterExtension`）とウィジェット（`WidgetRenderer_Default`）が初回から確実に描画されます。

### パッケージマネージャ導入 (RootHide / Irisin / Sileo)

```bash
# 1. RootHide ブートストラップ (Irisin) をインストール
vphone-launchpad-cli guest rpc iphone bootstrap.install '{"layout":"roothide"}'

# 2. 基本ツール群 (apt/dpkg/ssh/zsh 等: owngoal-bootstrap-vphone) をインストール
vphone-launchpad-cli guest rpc iphone bootstrap.packages

# 3. 進捗確認
vphone-launchpad-cli guest rpc iphone bootstrap.status
```

---

## 関連リポジトリ / Related Repositories

- `tqmane/vphone-cli` (`qemu-macos-x86_64`): `vphone-vm` ラッパー・インストーラ・Launchpad 連携
- `tqmane/qemu-vphone` (`macos-x86_64-vphone`): `vresearch101` + `apple-gfx-mmio` + `virtio-vsock-uds-pci`
- `tqmane/reims-vgpu` (`vphone-macos-x86_64`): 非 Apple GPU 向け `reims-vgpu-metal` (`XR10` / 2P / `ASTC` / `IOSurface` 同期・書き戻し)

---

## トラブルシューティング / Troubleshooting

- **`/private/tmp/vphone-shm` の空き容量不足 (`ENOSPC`)**:
  Spotlight (`mds`) が終了済み VM の削除ファイル FD を保持している場合、`vphone-vm` は自動的に空き容量を検査してフォールバックします。手動で解放するには:
  ```bash
  sudo umount -f /private/tmp/vphone-shm
  sudo mount_tmpfs -s 6442450944 /private/tmp/vphone-shm
  sudo touch /private/tmp/vphone-shm/.metadata_never_index
  sudo chmod 777 /private/tmp/vphone-shm
  ```
- **環境変数による調整**:
  - `VPHONE_MEM=4096M` — ゲスト RAM 容量の上書き
  - `VPHONE_SMP=6` — 仮想 CPU コア数の上書き
  - `VPHONE_DISK_CACHE=unsafe` — QEMU ディスクキャッシュモード（デフォルト `unsafe`）
  - `REIMS_VGPU_STATS=1` — 1 秒ごとのフレームレート統計出力



## VPhoneLaunchpad GUI Parity (Lakr 同一操作感)

iPhone の画面表示ウィンドウ（QEMU + `reims-vgpu` Metal）以外の操作感は、オリジナルの **VPhoneLaunchpad.app** および **`vphone-launchpad-cli`** と完全に揃えられています:

- **稼働状態のリアルタイム認識**: `VPhoneLaunchpadDiskHolder` / `VPhoneProcessHolder` が `qemu-system-aarch64` を認識するため、起動・停止・強制終了・`vphone-launchpad-cli status` / `vm list` がオリジナルと同様に機能します。
- **`vphone.sock` 全制御コマンド互換**: `ping`, `rpc`, `stop`, QMP 連携 `pause` / `resume` / `network`, ストリーミング `push` / `pull`, `screenshot`, `tap`, `swipe`, `key`, `type` をサポート。
- **ゲストシステムシートからのパッケージ環境管理**: VPhoneLaunchpad の「ゲストシステム…」シートから既存 VM に対してもワンクリックで RootHide（Irisin）および `owngoal-bootstrap-vphone` を導入可能。
- **初回起動時の TCG 自動チューニング**: `vphone-vm` が初回起動時に `FBLaunchWatchdogScale = 6.0` を自動適用し、壁紙・ウィジェットの描画を安定化します。
