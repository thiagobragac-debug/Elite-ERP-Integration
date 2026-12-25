import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';
import { lerLimite, lerLimites, linhasDeAnimais } from '../../hooks/useLimiteAnimais';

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
      .filter((a) => !/\.test\.|useLimiteAnimais\.ts$|database\.types\.ts$/.test(a))
      .filter((a) => /useLimiteAnimais\(|limite_animais_status/.test(ler(a)))
      .map((a) => a.split(/[\\/]/).pop())
      .sort();
    expect(usam).toEqual(['NotificationCenter.tsx', 'SeloDoLimite.tsx']);
  });

  const bovinos = { criacao: 'bovinos', nome: 'Bovinos', incluida: true, limite: 500, atual: 460 };
  const bufalos = {
    criacao: 'bufalos',
    nome: 'Búfalos',
    incluida: true,
    limite: 100,
    atual: 100,
    cadastro_bloqueado: true,
  };

  it('só gado: um aviso igual ao de sempre, com ou sem a lista de criações', () => {
    const antes = lerLimite({ limite: 500, atual: 460 });
    expect(lerLimites({ limite: 500, atual: 460 })).toEqual([antes]);
    expect(lerLimites({ limite: 500, atual: 460, criacoes: [bovinos] })).toEqual([antes]);
    expect(lerLimites({ limite: 500, atual: 0, criacoes: [] })).toEqual([]);
  });

  it('um aviso por criação, nunca somado, com a mais cheia na frente', () => {
    const avisos = lerLimites({ ...bovinos, criacoes: [bovinos, bufalos] });
    expect(avisos.map((a) => a.criacao)).toEqual(['bufalos', 'bovinos']);
    expect(avisos[0]).toMatchObject({
      situacao: 'bloqueado',
      titulo: 'Limite de animais atingido: Búfalos',
      texto: '100 de 100 em Búfalos. Cadastro e compra bloqueados; nascimento continua.',
    });
    expect(avisos[1].texto).toBe('460 de 500 animais do plano em uso.');
    expect(lerLimite({ ...bufalos, atual: 95, cadastro_bloqueado: false })?.texto).toBe(
      '95 de 100 em Búfalos.'
    );
  });

  it('criação fora do plano avisa, e limite zero dela não vira "sem limite"', () => {
    const fora = { criacao: 'tropa', nome: 'Tropa', incluida: false, limite: 0, atual: 3 };
    expect(lerLimites({ ...bovinos, criacoes: [bovinos, fora] })[0]).toMatchObject({
      criacao: 'tropa',
      situacao: 'bloqueado',
      texto: '3 em Tropa: o seu plano não inclui esta criação.',
    });
    const livre = { criacao: 'bovinos', nome: 'Bovinos', incluida: true, limite: 0, atual: 9000 };
    expect(linhasDeAnimais({ criacoes: [livre, fora] }).map((l) => l.criacao)).toEqual([
      'tropa',
      'bovinos',
    ]);
    expect(lerLimites({ criacoes: [livre] })).toEqual([]);
  });

  it('a Assinatura não conta animais por fora: usa a conta que bloqueia o cadastro', () => {
    const tela = ler('src/pages/Admin/TenantBilling.tsx');
    expect(tela).toContain('useUsoDosAnimais()');
    expect(tela).not.toMatch(/\.from\('animais'\)/);
  });

  it('pacote de outra criação não aumenta o limite do gado na tela', () => {
    expect(ler('src/contexts/TenantContext.tsx')).toContain(
      "metadata.animals && (metadata.criacao || 'bovinos') === 'bovinos'"
    );
  });
});
