import { readdirSync, readFileSync } from 'fs';
import { describe, expect, it } from 'vitest';
import { SAAS_MODULES } from '../../config/saasModules';

/**
 * O módulo se chama "Rebanho" em tudo o que a pessoa lê. "Bovinocultura" segue só como chave: está gravada
 * nos planos, nas permissões e nos endereços das telas, e trocá-la tiraria acesso de quem já usa.
 */
const arquivos = (pasta: string): string[] =>
  readdirSync(pasta, { withFileTypes: true }).flatMap((e) =>
    e.isDirectory()
      ? arquivos(`${pasta}/${e.name}`)
      : /\.tsx?$/.test(e.name) && !/\.test\.|database\.types/.test(e.name)
        ? [`${pasta}/${e.name}`]
        : []
  );

/** Tira da linha os usos como chave, caminho ou nome de componente. */
const soTexto = (linha: string): string =>
  linha
    .replace(/\/\/.*$|^\s*(\/?\*).*$/, '')
    .replace(/\/Bovinocultura\b/g, '')
    .replace(/\w+Bovinocultura\w*|Bovinocultura(?=[A-Z])\w*/g, '')
    .replace(/(['"`])Bovinocultura:/g, '')
    .replace(/(label|r|moduleName)(: |=)['"]Bovinocultura/g, 'TEXTO Bovinocultura')
    .replace(/(['"])Bovinocultura\1|^\s*Bovinocultura:/g, '')
    // valor já gravado nas reformas de pasto; na tela aparece "Integração (ILP)"
    .replace('Integração Lavoura-Bovinocultura', '');

describe('nome do módulo na tela', () => {
  it('nenhuma tela mostra "Bovinocultura"', () => {
    const achados = arquivos('src').flatMap((a) =>
      readFileSync(a, 'utf8')
        .split('\n')
        .map((linha, i) => ({ onde: `${a}:${i + 1}`, texto: soTexto(linha) }))
        .filter((l) => l.texto.includes('Bovinocultura'))
        .map((l) => l.onde)
    );
    expect(achados).toEqual([]);
  });

  it('a chave do plano continua a mesma, com o nome novo', () => {
    expect(SAAS_MODULES.find((m) => m.id === 'Bovinocultura')?.label).toBe('Rebanho');
  });
});
