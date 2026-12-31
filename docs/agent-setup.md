# AGY / Codex エージェント設定

共通の運用・権限・モデル昇格方針は [SUBAGENTS.md](../SUBAGENTS.md) を正とする。以下はプロバイダー固有の設定と起動方法のみを扱う。

## AGY

`.agents/agents/hayabusa-orchestrator.md` を主エージェントとして選択する。CLI ではリポジトリのルートで次のように起動する。

```sh
agy --agent hayabusa-orchestrator
```

同じディレクトリに8種類のサブエージェントを登録済み。通常の実装・QA は `flash`、親・Reviewer は `pro` を使用する。公式の YAML モデル指定はティア（`inherit` / `flash` / `pro`）であり、Sol/Neon/Terra/Oxigen/Luna との一対一対応やレビューの Low/Medium をファイルで保証できない。通常担当の昇格は親が判断し、同じ役割で `pro` の臨時担当を起動する。親を選択した際の実モデル・推論レベルは UI/CLI の利用可能な選択肢で確認する。サブエージェント最大6体は運用上限として親に指示し、実製品の上限を超えない。

## Codex

信頼済みの Hayabusa プロジェクトで起動する。親は通常セッション自体であり AGENTS.md を入り口に SUBAGENTS.md に従う。

```sh
codex
```

`.codex/config.toml` は親の既定値として GPT-6.2 Sol High、サブエージェントの既定値として GPT-6.1 Terra Low、最大6体を設定する。8種類の役割は `.codex/agents/` に置く。実装・QA 担当の TOML に個別モデルを固定しないため、親の起動指定で Luna High（`gpt-6-luna`, high）、例外的に Sol（`gpt-6.2-sol`, 必要な推論レベル）へ昇格できる。Reviewer は Sol に固定し推論レベルは Low を既定とし、必要に応じ起動時に Medium を指定する。Neon/Oxigen の正式 ID・アカウント上の利用可否は未確認のためハードコードしない。実際の設定とモデル可用性は初回起動時に確認し、非対応時はユーザーと調整する。

いずれのプロバイダーも親の承認・セキュリティ設定を変更しない。Reviewer の書き込み禁止は役割指示であって、独立した権限サンドボックスを保証するものではない。AGY と Codex のネイティブ機能による読み込み・起動は実環境で別途確認する。

## 共通の開始指示

> Hayabusa の親エージェントとして AGENTS.md、SUBAGENTS.md、TESTING.md、HANDOFF.md、関連する実装仕様に従い、最新 Git 状態から未完了の Phase を再開せよ。登録された専門サブエージェントを必要に応じて起動し、成果の独立レビューと統合検証を行え。利用制限に備えて小さくコミットし、交代時に HANDOFF.md を更新せよ。

## 公式情報

- [Antigravity Custom subagents](https://antigravity.google/docs/subagents/)
- [Codex Subagents](https://learn.chatgpt.com/docs/agent-configuration/subagents)
- [Codex Config basics](https://learn.chatgpt.com/docs/config-file/config-basic)
- [Codex Models](https://learn.chatgpt.com/docs/models?surface=cli)
