import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';

/**
 * Quantidade ou peso escrito direto na tela sai com ponto ("2185.5 kg"). O padrão brasileiro é
 * vírgula: use quantia(). Achado na rotina de 24/12/2026, com a primeira quantidade quebrada.
 */
const CAMPO =
  'quantidade|quantidade_sistema|quantidade_encontrada|quantidade_atendida|saldo_atual|estoque_atual|estoque_minimo|peso_atual|peso_entrada|peso_final|peso_desmama|peso_nascimento|peso_registrado|gmd_alvo|gmd_atual|litros|area|consumo_estimado|capacidade_tanque|capacidade_maxima';
// {x.quantidade} kg | ${x.quantidade} kg | {x.area} ha
const CRU = new RegExp(
  `(?<![=\\w])\\$?\\{\\w+\\??\\.(?:${CAMPO})(?: (?:\\|\\||\\?\\?) [^}]{1,4})?\\}\\s*(?:kg|ha|L\\b|@|/|\\{|\\$\\{|\\|)`
);

/**
 * A lista de nomes acima deixou passar 30 pontos com outros nomes. Esta regra olha a unidade:
 * variável escrita direto antes de kg, ha, @, L, km ou UA. Constante em maiúsculas é número inteiro.
 */
const POR_UNIDADE =
  /(?<![=\w])\$?\{([a-z]\w*(?:\??\.\w+|\[\d\])*(?: (?:\|\||\?\?) \w+)?)\}\s*(?:kg|ha|@(?!\w)|L|km|UA)(?!\w)/g;
// Texto que já saiu de decimal() ou quantia(), ou que não é quantidade.
const JA_FORMATADO: Record<string, string[]> = {
  'PastureRelocateForm.tsx': ['uaHa', 'afterUaHa'],
  'RomaneioEmbarqueModal.tsx': ['arrobas', 'arrobasTotal'],
  'bovinocultura.ts': ['totalArrobas'],
  'ScaleContext.tsx': ['pid'],
  'scaleParsers.ts': ['l.peso'], // diagnóstico técnico para o suporte da balança
};

// Monta a dose enviada ao banco, que lê ponto decimal.
const PERMITIDO = [/HealthManagement\.tsx$/];

const arquivos = (dir: string): string[] =>
  readdirSync(dir, { withFileTypes: true }).flatMap((e) =>
    e.isDirectory()
      ? arquivos(join(dir, e.name))
      : /\.tsx?$/.test(e.name) && !/\.test\./.test(e.name)
        ? [join(dir, e.name)]
        : []
  );

describe('quantidade na tela', () => {
  it('passa por quantia(), nunca crua', () => {
    const achados = arquivos(join(process.cwd(), 'src'))
      .filter((f) => !PERMITIDO.some((p) => p.test(f)))
      .flatMap((f) =>
        readFileSync(f, 'utf8')
          .split('\n')
          .map((l, i) => (CRU.test(l) ? `${f}:${i + 1} ${l.trim().slice(0, 120)}` : ''))
          .filter(Boolean)
      );
    expect(achados).toEqual([]);
  });

  it('nenhuma variável crua antes de uma unidade de medida', () => {
    const achados = arquivos(join(process.cwd(), 'src')).flatMap((f) => {
      const pode = JA_FORMATADO[f.split(/[\\/]/).pop() ?? ''] ?? [];
      return readFileSync(f, 'utf8')
        .split('\n')
        .flatMap((l, i) =>
          [...l.matchAll(POR_UNIDADE)]
            .filter((m) => !/^\s*(?:\/\/|\*)/.test(l) && !pode.includes(m[1]))
            .map((m) => `${f}:${i + 1} ${m[0]}`)
        );
    });
    expect(achados).toEqual([]);
  });

  it('reconhece o defeito que originou a trava', () => {
    expect(CRU.test("{w.saldo_atual} / {w.capacidade_maxima || '∞'}")).toBe(true);
    expect(CRU.test('`${f.litros}L`')).toBe(true);
    expect(CRU.test('{quantia(w.saldo_atual)} kg')).toBe(false);
  });
});
