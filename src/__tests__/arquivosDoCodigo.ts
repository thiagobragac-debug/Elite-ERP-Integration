import { readdirSync } from 'node:fs';

/**
 * Arquivos de código (sem testes) de uma pasta, para as travas que leem o fonte.
 * Não use fs.globSync: só existe a partir do Node 22 e o CI roda no 20.
 */
export const arquivosDoCodigo = (pasta: string, extensao: RegExp = /\.tsx?$/): string[] =>
  readdirSync(pasta, { recursive: true, encoding: 'utf8' })
    .map((a) => `${pasta}/${a.replace(/\\/g, '/')}`)
    .filter((a) => extensao.test(a) && !/\.test\./.test(a));
