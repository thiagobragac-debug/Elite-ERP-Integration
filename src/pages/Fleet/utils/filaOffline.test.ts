import { beforeEach, describe, expect, it, vi } from 'vitest';
import {
  classificarErro,
  codigoDaRegra,
  criarFilaOffline,
  EVENTO_FILA,
  ehChaveDuplicada,
  processarFila,
} from './filaOffline';
import { checklistPadrao } from '../hooks/useFleetControls';

describe('fila offline', () => {
  beforeEach(() => localStorage.clear());

  it('guarda, lê e remove por cliente', () => {
    const fila = criarFilaOffline<{ id: string; x: number }>('teste');
    fila.enfileirar('t1', { id: 'a', x: 1 });
    fila.enfileirar('t2', { id: 'b', x: 2 });
    expect(fila.ler('t1').map((i) => i.id)).toEqual(['a']);
    expect(fila.ler('t2').map((i) => i.id)).toEqual(['b']);
    fila.remover('t1', 'a');
    expect(fila.ler('t1')).toEqual([]);
    expect(fila.ler('t2')).toHaveLength(1);
  });

  it('sem espaço no aparelho lança erro, em vez de a tela dizer que guardou', () => {
    const cheio = vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new Error('QuotaExceededError');
    });
    const fila = criarFilaOffline<{ id: string }>('teste');
    expect(() => fila.enfileirar('t1', { id: 'a' })).toThrow(/NÃO foi guardado/);
    cheio.mockRestore();
  });

  it('o mesmo id não duplica na fila', () => {
    const fila = criarFilaOffline<{ id: string; x: number }>('teste');
    fila.enfileirar('t1', { id: 'a', x: 1 });
    fila.enfileirar('t1', { id: 'a', x: 2 });
    const lista = fila.ler('t1');
    expect(lista).toHaveLength(1);
    expect(lista[0].registro.x).toBe(2);
  });

  it('conteúdo corrompido vira fila vazia', () => {
    localStorage.setItem('tauze:teste:t1', '{nao-json');
    expect(criarFilaOffline<{ id: string }>('teste').ler('t1')).toEqual([]);
  });

  it('chave duplicada conta como entregue', () => {
    expect(ehChaveDuplicada({ code: '23505' })).toBe(true);
    expect(ehChaveDuplicada({ message: 'duplicate key value' })).toBe(true);
    expect(ehChaveDuplicada({ message: 'outro erro' })).toBe(false);
  });
});

describe('checklist padrão', () => {
  it('implemento tem lista própria, sem itens de motor', () => {
    const itens = checklistPadrao('Implemento').map((i) => i.item);
    expect(itens.some((i) => /óleo do motor/i.test(i))).toBe(false);
    expect(itens.length).toBeGreaterThan(0);
  });

  it('caminhão inclui documentos a bordo; trator não', () => {
    expect(checklistPadrao('Caminhão').some((i) => /Documentos/.test(i.item))).toBe(true);
    expect(checklistPadrao('Trator').some((i) => /Documentos/.test(i.item))).toBe(false);
  });

  it('freio e direção são críticos e começam como OK', () => {
    const itens = checklistPadrao('Trator');
    expect(itens.find((i) => i.item === 'Freios')?.critico).toBe(true);
    expect(itens.every((i) => i.ok)).toBe(true);
  });
});

describe('fila offline — PCT-28 (FRO-09): nada é descartado sozinho', () => {
  beforeEach(() => localStorage.clear());

  const nova = () => criarFilaOffline<{ id: string; x: number }>('teste');

  it('classifica os erros', () => {
    expect(classificarErro({ code: '23505', message: 'duplicate key' }).tipo).toBe('ENTREGUE');
    expect(classificarErro({ status: 401, message: 'JWT expired' }).tipo).toBe('SESSAO');
    expect(classificarErro({ code: 'SESSAO_EXPIRADA', message: 'x' }).mensagem).toBe(
      'Sessão expirada, entre de novo.'
    );
    expect(classificarErro({ status: 503, message: 'x' }).tipo).toBe('TEMPORARIO');
    expect(classificarErro({ status: 429, message: 'x' }).tipo).toBe('TEMPORARIO');
    // permissão e erro desconhecido são só deste registro: não seguram os de trás
    expect(classificarErro({ code: '42501', message: 'permission denied' }).tipo).toBe('DO_ITEM');
    expect(classificarErro({ code: 'P0001', message: 'Saldo insuficiente' }).tipo).toBe('RECUSADO');
    expect(classificarErro({ code: '23503', message: 'fk' }).tipo).toBe('RECUSADO');
    expect(classificarErro({ code: '22023', message: 'regra' }).tipo).toBe('RECUSADO');
    expect(classificarErro(new TypeError('Failed to fetch')).tipo).toBe('REDE');
    // erro que não conhecemos: nunca descarta
    expect(classificarErro({ code: 'XX999', message: 'estranho' }).tipo).toBe('DO_ITEM');
    expect(classificarErro({ status: 500, code: '57014', message: 'timeout' }).tipo).toBe(
      'DO_ITEM'
    );
    expect(classificarErro({ status: 500, message: 'fora' }).tipo).toBe('TEMPORARIO');
    // o supabase-js devolve status 0 quando a resposta não chegou
    expect(classificarErro({ status: 0, message: 'x' }).tipo).toBe('REDE');
  });

  it('sessão vencida: os itens continuam na fila e o laço para', async () => {
    const fila = nova();
    fila.enfileirar('t1', { id: 'a', x: 1 });
    fila.enfileirar('t1', { id: 'b', x: 2 });
    const enviar = vi.fn().mockRejectedValue({ status: 401, message: 'JWT expired' });
    const r = await processarFila({ fila, tenantId: 't1', enviar });
    expect(r.parou).toBe(true);
    expect(enviar).toHaveBeenCalledTimes(1);
    const itens = fila.ler('t1');
    expect(itens).toHaveLength(2);
    expect(itens[0].ultimoErro).toBe('Sessão expirada, entre de novo.');
    expect(itens[0].situacao).toBe('PENDENTE');
    expect(itens[0].tentativas).toBe(1);
  });

  it('erro de regra deixa o item RECUSADO, guardado, e segue para o próximo', async () => {
    const fila = nova();
    fila.enfileirar('t1', { id: 'a', x: 1 });
    fila.enfileirar('t1', { id: 'b', x: 2 });
    const enviar = vi
      .fn()
      .mockRejectedValueOnce({ code: 'P0001', message: 'Saldo insuficiente no tanque' })
      .mockResolvedValueOnce(undefined);
    const r = await processarFila({ fila, tenantId: 't1', enviar });
    expect(r).toMatchObject({ enviados: 1, recusados: 1, parou: false });
    const itens = fila.ler('t1');
    expect(itens.map((i) => i.id)).toEqual(['a']);
    expect(itens[0].situacao).toBe('RECUSADO');
    expect(itens[0].ultimoErro).toContain('Saldo insuficiente');
  });

  it('recusado não é reenviado sozinho, só quando pedido por id', async () => {
    const fila = nova();
    fila.enfileirar('t1', { id: 'a', x: 1 });
    fila.atualizar('t1', 'a', { situacao: 'RECUSADO', ultimoErro: 'regra' });
    const enviar = vi.fn().mockResolvedValue(undefined);
    expect((await processarFila({ fila, tenantId: 't1', enviar })).enviados).toBe(0);
    expect(enviar).not.toHaveBeenCalled();
    expect(
      (await processarFila({ fila, tenantId: 't1', enviar, somenteIds: ['a'] })).enviados
    ).toBe(1);
    expect(fila.ler('t1')).toEqual([]);
  });

  it('chave repetida conta como entregue', async () => {
    const fila = nova();
    fila.enfileirar('t1', { id: 'a', x: 1 });
    const enviar = vi.fn().mockRejectedValue({ code: '23505', message: 'duplicate key' });
    const r = await processarFila({ fila, tenantId: 't1', enviar });
    expect(r.enviados).toBe(1);
    expect(fila.ler('t1')).toEqual([]);
  });

  it('tela aberta e envio automático juntos: cada registro vai uma vez só', async () => {
    const fila = nova();
    fila.enfileirar('t1', { id: 'a', x: 1 });
    fila.enfileirar('t1', { id: 'b', x: 2 });
    const enviar = vi.fn(async () => {
      await Promise.resolve();
    });
    const [r1, r2] = await Promise.all([
      processarFila({ fila, tenantId: 't1', enviar }),
      processarFila({ fila, tenantId: 't1', enviar }),
    ]);
    expect(enviar).toHaveBeenCalledTimes(2);
    expect(r1.enviados + r2.enviados).toBe(2);
  });

  it('registro descartado enquanto outro sobe não é enviado', async () => {
    const fila = nova();
    fila.enfileirar('t1', { id: 'a', x: 1 });
    fila.enfileirar('t1', { id: 'b', x: 2 });
    const enviar = vi.fn(async () => {
      fila.remover('t1', 'b');
    });
    await processarFila({ fila, tenantId: 't1', enviar });
    expect(enviar).toHaveBeenCalledTimes(1);
  });

  it('recusa por regra guarda o código, para a tela pedir a confirmação certa', async () => {
    const fila = nova();
    fila.enfileirar('t1', { id: 'a', x: 1 });
    const enviar = vi.fn().mockRejectedValue({
      code: '22023',
      message: 'LEITURA_SUSPEITA: a leitura está 41.930 h acima',
    });
    await processarFila({ fila, tenantId: 't1', enviar });
    expect(fila.ler('t1')[0]).toMatchObject({
      situacao: 'RECUSADO',
      regra: 'LEITURA_SUSPEITA',
      ultimoErro: 'a leitura está 41.930 h acima',
    });
    expect(codigoDaRegra('Saldo insuficiente: falta')).toBeNull();
  });

  it('toda mudança na fila avisa as telas abertas', () => {
    const ouvir = vi.fn();
    window.addEventListener(EVENTO_FILA, ouvir);
    const fila = nova();
    fila.enfileirar('t1', { id: 'a', x: 1 });
    fila.remover('t1', 'a');
    window.removeEventListener(EVENTO_FILA, ouvir);
    expect(ouvir).toHaveBeenCalledTimes(2);
  });

  it('um registro sem permissão não segura os que vêm atrás', async () => {
    const fila = nova();
    fila.enfileirar('t1', { id: 'a', x: 1 });
    fila.enfileirar('t1', { id: 'b', x: 2 });
    const r = await processarFila({
      fila,
      tenantId: 't1',
      enviar: async (reg) => {
        if (reg.id === 'a') {
          throw Object.assign(new Error('permission denied'), { code: '42501' });
        }
      },
    });
    expect(r).toMatchObject({ enviados: 1, parou: false });
    expect(fila.ler('t1')).toMatchObject([{ id: 'a', situacao: 'PENDENTE' }]);
    expect(fila.ler('t1')[0].ultimoErro).toMatch(/sem permissão/);
  });
});
