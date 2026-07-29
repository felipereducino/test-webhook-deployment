// Os 12 tipos abaixo espelham release-please-config.json → changelog-sections.
// Mexeu em um, mexa no outro: tipo ausente do changelog-sections é DESCARTADO
// pelo filterCommits antes do cálculo de versão (ver docs/ci/armadilhas.md #3).
export default {
  extends: ['@commitlint/config-conventional'],
  rules: {
    'type-enum': [2, 'always', [
      'feat', 'fix', 'hotfix', 'chore', 'perf', 'revert',
      'docs', 'style', 'refactor', 'test', 'build', 'ci',
    ]],
  },
};
