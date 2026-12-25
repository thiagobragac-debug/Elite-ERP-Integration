import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';
import { lerLimite } from '../../hooks/useLimiteAnimais';

/** O limite do plano já apareceu em duas faixas na mesma tela. Agora só no sino e no selo "507/500". */
const ler = (a: string) => readFileSync(a, 'utf8');

describe('aviso de limite de animais', () => {
  it('avisa de 90% em diante, com a situação certa', () => {
    expect(lerLimite(null)).toBeNull();
    expect(lerLimite({ limite: 0, atual: 10 })).toBeNull();
    expect(lerLimite({ limite: 500, atual: 449 })).toBeNull();
    expect(lerLimite({ limite: 500, atual: 450 })?.situacao).toBe('perto');
    expect(lerLimite({ limite: 500, atual: 507, acima: true })?.situacao).toBe('tolerancia');
    expect(
      lerLimite({ limite: 500, atual: 507, acima: true, cadastro_bloqueado: true })
    ).toMatchObject({
      situacao: 'bloqueado',
      texto: '507 de 500 animais do plano. Cadastro e compra bloqueados; nascimento continua.',
    });
  });

  it('o texto é curto: até 100 letras mesmo com rebanho grande', () => {
    for (const s of [{}, { acima: true }, { acima: true, cadastro_bloqueado: true }]) {
      const aviso = lerLimite({ limite: 100000, atual: 100500, ...s });
      expect(aviso?.texto.length).toBeLessThanOrEqual(100);
    }
  });

  it('só o sino e o selo mostram o aviso, nunca uma faixa', () => {
    const usam = arquivosDoCodigo('src')
      .filter((a) => !/\.test\.|useLimiteAnimais\.ts$/.test(a))
      .filter((a) => /useLimiteAnimais\(|limite_animais_status/.test(ler(a)))
      .map((a) => a.split(/[\\/]/).pop())
      .sort();
    expect(usam).toEqual(['NotificationCenter.tsx', 'SeloDoLimite.tsx']);
  });
});
