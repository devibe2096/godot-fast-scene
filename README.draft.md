# Fast Scene

[日本語](#日本語) | [English](#english)

## 日本語

Godot 4 のエディター拡張（プラグイン）です。

- よく使うゲーム画面（シーン）をサムネイル付きで一覧にして、1クリックで開いたり実行したりできます
- レベル（ステージ）間の行き来や、レベルエディターへの移動を素早くするために作りました
- 登録内容はテキストファイルに保存されるので、チームで同じ一覧を共有できます

### スクリーンショット

エディター下部のドックに、ステージのサムネイルが並んでいます。

![Fast Scene のドック（下のパネル）にステージのサムネイルが並んでいる画面](docs/screenshot.png)

開いているシーンを「Add Current Scene」で登録し、「Edit Scene」でステージを切り替えている様子です（同梱のデモシーンを使用）。

![Add Current Scene で登録し、Edit Scene でシーンを切り替える様子](docs/demo.webp)

### 使い方

動作環境: Godot 4.8 で動作確認（`project.godot` の設定による）。Windows で確認しています。

インストール:

1. このリポジトリの `addons/fast_scene/` を、自分のプロジェクトの `addons/` フォルダーにコピーします。
2. Godot で「プロジェクト → プロジェクト設定 → プラグイン」を開き、「Fast Scene」を有効にします。
3. エディターに「Fast Scene」ドックが追加されます。

このリポジトリ自体がデモ用の Godot プロジェクトです。`demo/` に仮のシーンが入っているので、クローンしてそのまま開けば試せます。

主な操作:

| やりたいこと | 操作 |
| --- | --- |
| 今開いているシーンを登録 | Add Current Scene（サムネイルも自動で作られます） |
| そのシーンを実行 | Run Scene |
| エディターで開く | Edit Scene |
| 決まったシーンを F9 で実行 | 欄のチェックをオンにして F9 |
| ファイルのパスをコピー | コピーのボタン |
| 並べ替え・分類 | ドラッグ、タブ |

### 使った技術

- GDScript（Godot のスクリプト言語）。エディター拡張（`EditorPlugin`）として実装
- 登録内容の保存にプレーンテキスト（`quick_scenes.txt`）を使用
- シーンの参照に Godot の UID を使用（ファイルを移動・改名しても登録が外れません）
- [KoBeWi](https://github.com/KoBeWi) 氏の Quick Scene Runner（MIT License）をもとに、機能を追加・再設計しています
- ライセンス: MIT（[LICENSE](LICENSE)）

---

## English

A Godot 4 editor plugin.

- Lists frequently used scenes with thumbnails, and lets you run or open them with one click.
- Built to make it quick to move between levels and jump into the level editor.
- The list is saved as a plain text file, so a team can share the same list.

### Screenshots

The dock at the bottom of the editor shows thumbnails of stages.

![The Fast Scene dock at the bottom of the editor, showing stage thumbnails](docs/screenshot.png)

Registering the open scene with "Add Current Scene" and switching stages with "Edit Scene" (using the bundled demo scenes).

![Registering a scene with Add Current Scene and switching scenes with Edit Scene](docs/demo.webp)

### Usage

Requirements: tested with Godot 4.8 (as set in `project.godot`) on Windows.

Installation:

1. Copy `addons/fast_scene/` from this repository into your project's `addons/` folder.
2. In Godot, open Project > Project Settings > Plugins and enable "Fast Scene".
3. A "Fast Scene" dock is added to the editor.

This repository is itself a small Godot demo project; `demo/` contains placeholder scenes, so you can clone it and open it to try the plugin.

Main operations:

| To do this | Do this |
| --- | --- |
| Register the currently open scene | Add Current Scene (a thumbnail is created automatically) |
| Run that scene | Run Scene |
| Open it in the editor | Edit Scene |
| Run a chosen scene with F9 | Tick the entry's checkbox, then press F9 |
| Copy the file path | Copy button |
| Reorder / group | Drag and drop, tabs |

### Technology

- GDScript (Godot's scripting language), implemented as an editor plugin (`EditorPlugin`)
- Plain text file (`quick_scenes.txt`) for saving the list
- Godot UIDs to reference scenes (entries survive moving or renaming files)
- Based on Quick Scene Runner by KoBeWi (MIT License), with added and redesigned features
- License: MIT ([LICENSE](LICENSE))
