# CI reruns and tag releases

## Actions artifacts and Windows reuse

- A rerun keeps `GITHUB_RUN_ID`, `GITHUB_RUN_NUMBER`, `GITHUB_SHA`, and
  `GITHUB_REF`; `GITHUB_RUN_ATTEMPT` increments. Filenames based on the run
  number therefore repeat. [Variables](https://docs.github.com/en/actions/reference/workflows-and-actions/variables#default-environment-variables),
  [Reruns](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs).
- **Re-run all jobs** schedules the whole workflow; plan to rebuild its required
  artifacts. **Re-run failed jobs** also reruns their dependents; jobs outside
  that set keep their previous job outputs. That is not an artifact retention
  guarantee. The artifact API lists by run ID, not attempt; an attempt suffix
  labels an upload but does not make it a backup.
  [Reruns](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/re-run-workflows-and-jobs),
  [List workflow run artifacts](https://docs.github.com/en/rest/actions/artifacts#list-workflow-run-artifacts).
- Reuse a Windows artifact only if it exists, has not expired, and matches the
  target commit and build identity. Prefer the producer's artifact ID over a
  name-only lookup. For a separate run, use the explicit source run ID and a
  token with Actions read access. If verification fails, rebuild or leave
  Windows out of that publish. [Artifact IDs](https://github.com/actions/upload-artifact#outputs),
  [Cross-run downloads](https://github.com/actions/download-artifact#download-artifacts-from-other-workflow-runs-or-repositories).

## Partial publish to a tag

- For a mutable release, look up the exact tag and list its assets. Upload only
  the verified files in this publish; unrelated assets stay attached. If the
  release needs to be created, `gh release create TAG --verify-tag` requires an
  existing tag. [Release by tag](https://docs.github.com/en/rest/releases/releases#get-a-release-by-tag-name),
  [List release assets](https://docs.github.com/en/rest/releases/assets#list-release-assets),
  [CLI create](https://cli.github.com/manual/gh_release_create).
- Uploading an existing filename fails by default. Skip a verified identical
  asset, use a distinct name, or explicitly replace just the matching asset.
  `gh release upload TAG FILE --clobber` deletes the match before upload; a
  failed upload can leave it missing. Published immutable releases cannot add,
  replace, or delete assets; stage in a draft until complete, or use a new tag.
  [Upload API](https://docs.github.com/en/rest/releases/assets#upload-a-release-asset),
  [CLI upload](https://cli.github.com/manual/gh_release_upload),
  [Immutable releases](https://docs.github.com/en/code-security/concepts/supply-chain-security/immutable-releases).
