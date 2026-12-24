/**
 * Fila local genérica para registros que não podem se perder quando o sinal falha (curral, posto,
 * pasto). Cada registro tem um id gerado no aparelho; reenviar é seguro porque o servidor recusa a
 * chave repetida (ou responde sucesso ao mesmo id) e o aplicativo conta a duplicata como entregue.
 *
 * PCT-28 · FRO-09: NADA sai da fila sozinho a não ser o que o servidor confirmou. Erro de regra
 * deixa o item como RECUSADO (continua guardado, com o motivo); sessão vencida, servidor fora e
 * limite de requisições deixam como PENDENTE e param o envio. Só o usuário descarta.
 */
type SituacaoFila = 'PENDENTE' | 'RECUSADO';

export interface ItemFilaOffline<T = Record<string, unknown>> {
  id: string;
  registro: T;
  guardadoEm: string;
  tentativas?: number;
  ultimoErro?: string | null;
  /** código da regra que recusou (ex.: COMBUSTIVEL_DIVERGENTE), para a tela pedir a confirmação certa */
  regra?: string | null;
  situacao?: SituacaoFila;
}

/** Avisa as telas abertas que a fila do aparelho mudou (outra tela ou o envio automático). */
export const EVENTO_FILA = 'tauze:fila-mudou';

/** "LEITURA_SUSPEITA: a leitura..." → "LEITURA_SUSPEITA" */
export const codigoDaRegra = (mensagem?: string): string | null =>
  /^([A-Z]+(?:_[A-Z]+)+): /.exec(mensagem || '')?.[1] ?? null;

export const criarFilaOffline = <T extends { id: string }>(nome: string) => {
  const chave = (tenantId: string) => `tauze:${nome}:${tenantId}`;

  const ler = (tenantId: string): ItemFilaOffline<T>[] => {
    try {
      const bruto = localStorage.getItem(chave(tenantId));
      const lista = bruto ? JSON.parse(bruto) : [];
      return Array.isArray(lista) ? lista : [];
    } catch {
      return [];
    }
  };

  const gravar = (tenantId: string, fila: ItemFilaOffline<T>[]): boolean => {
    try {
      if (fila.length === 0) {
        localStorage.removeItem(chave(tenantId));
      } else {
        localStorage.setItem(chave(tenantId), JSON.stringify(fila));
      }
      window.dispatchEvent(new Event(EVENTO_FILA));
      return true;
    } catch {
      return false; // armazenamento cheio ou bloqueado
    }
  };

  return {
    nome,
    ler,
    /** Lança se o aparelho não conseguiu guardar: a tela não pode dizer "guardado" e perder o registro. */
    enfileirar: (tenantId: string, registro: T) => {
      const guardou = gravar(tenantId, [
        ...ler(tenantId).filter((i) => i.id !== registro.id),
        {
          id: registro.id,
          registro,
          guardadoEm: new Date().toISOString(),
          tentativas: 0,
          ultimoErro: null,
          situacao: 'PENDENTE',
        },
      ]);
      if (!guardou) {
        throw new Error(
          'Sem sinal e sem espaço no aparelho: o registro NÃO foi guardado. Não feche esta tela; libere espaço ou tente com sinal.'
        );
      }
    },
    remover: (tenantId: string, id: string) =>
      gravar(
        tenantId,
        ler(tenantId).filter((i) => i.id !== id)
      ),
    /** Atualiza o estado do item (tentativas, motivo, situação) sem mexer no registro. */
    atualizar: (tenantId: string, id: string, parcial: Partial<ItemFilaOffline<T>>) =>
      gravar(
        tenantId,
        ler(tenantId).map((i) => (i.id === id ? { ...i, ...parcial, id: i.id } : i))
      ),
  };
};

export type FilaOffline<T extends { id: string }> = ReturnType<typeof criarFilaOffline<T>>;

export const novoId = (): string =>
  typeof crypto !== 'undefined' && 'randomUUID' in crypto
    ? crypto.randomUUID()
    : 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
        const r = (Math.random() * 16) | 0;
        return (c === 'x' ? r : (r & 0x3) | 0x8).toString(16);
      });

/** Chave repetida no servidor = o registro já tinha chegado. */
export const ehChaveDuplicada = (err: any): boolean =>
  err?.code === '23505' || String(err?.message || '').includes('duplicate key');

/** Falha de rede (sem resposta do servidor), não erro de regra de negócio. */
const ehFalhaDeRede = (err: any): boolean => {
  if (typeof navigator !== 'undefined' && navigator.onLine === false) {
    return true;
  }
  if (err?.status === 0) {
    return true; // o supabase-js devolve 0 quando a resposta não chegou
  }
  const msg = String(err?.message || err || '').toLowerCase();
  return (
    err?.name === 'TypeError' ||
    msg.includes('failed to fetch') ||
    msg.includes('networkerror') ||
    msg.includes('network request failed') ||
    msg.includes('load failed') ||
    msg.includes('network error') ||
    msg.includes('aborted') ||
    msg.includes('timed out')
  );
};

type TipoErroFila = 'ENTREGUE' | 'REDE' | 'SESSAO' | 'TEMPORARIO' | 'RECUSADO' | 'DO_ITEM';

interface ClasseErroFila {
  tipo: TipoErroFila;
  mensagem: string;
  regra?: string | null;
}

export const MSG_SESSAO_EXPIRADA = 'Sessão expirada, entre de novo.';

/** Erro de regra de negócio do banco: repetir o mesmo envio não adianta, o usuário precisa corrigir. */
const CODIGOS_DE_REGRA = ['22023', '23503', '23502', '23514', '23P01', 'P0001'];

/**
 * Decide o destino de um registro cujo envio falhou.
 *  - ENTREGUE: o servidor já tinha o registro (chave repetida);
 *  - REDE / SESSAO / TEMPORARIO: mantém PENDENTE e para o laço (tentar o próximo daria o mesmo erro);
 *  - RECUSADO: regra de negócio; mantém o item com o motivo e segue para o próximo;
 *  - DO_ITEM: permissão ou erro só deste registro; continua PENDENTE, mas não segura os de trás.
 */
export function classificarErro(err: any): ClasseErroFila {
  if (ehChaveDuplicada(err)) {
    return { tipo: 'ENTREGUE', mensagem: '' };
  }
  const texto = String(err?.message || err || 'erro desconhecido');
  const baixo = texto.toLowerCase();
  const status = Number(err?.status ?? err?.statusCode ?? 0);
  const code = String(err?.code || '');

  if (
    code === 'SESSAO_EXPIRADA' ||
    status === 401 ||
    code === 'PGRST301' ||
    /jwt|not authenticated/.test(baixo)
  ) {
    return { tipo: 'SESSAO', mensagem: MSG_SESSAO_EXPIRADA };
  }
  if (ehFalhaDeRede(err)) {
    return { tipo: 'REDE', mensagem: 'Sem conexão com a internet.' };
  }
  // 500 com código do banco é erro deste registro; sem código, é o servidor fora
  if (status === 408 || status === 429 || status > 500 || (status === 500 && !code)) {
    return {
      tipo: 'TEMPORARIO',
      mensagem: 'O servidor está indisponível ou ocupado; vamos tentar de novo.',
    };
  }
  if (
    status === 403 ||
    code === '42501' ||
    baixo.includes('row-level security') ||
    baixo.includes('acesso negado')
  ) {
    return {
      tipo: 'DO_ITEM',
      mensagem:
        'Seu perfil está sem permissão para este lançamento agora. Peça liberação ao administrador.',
    };
  }
  if (CODIGOS_DE_REGRA.includes(code)) {
    const regra = err?.regra ?? codigoDaRegra(texto);
    return { tipo: 'RECUSADO', mensagem: texto.replace(`${regra}: `, ''), regra };
  }
  // erro que não sabemos classificar: nunca descarta; fica pendente com o motivo
  return { tipo: 'DO_ITEM', mensagem: texto };
}

interface ResultadoEnvioFila {
  enviados: number;
  recusados: number;
  /** o envio parou antes do fim (sem rede, sessão vencida, servidor fora) */
  parou: boolean;
  motivoParada: ClasseErroFila | null;
  /** última falha, tenha ou não parado o envio */
  ultimaFalha: ClasseErroFila | null;
}

interface OpcoesEnvio<T extends { id: string }> {
  fila: FilaOffline<T>;
  tenantId: string;
  enviar: (registro: T) => Promise<void>;
  somenteIds?: string[];
}

const emAndamento = new Map<string, Promise<unknown>>();

/**
 * Reenvia a fila em ordem. `somenteIds` restringe a esses itens (e inclui os RECUSADOS entre eles,
 * para o "corrigir e reenviar"). Sem `somenteIds`, itens RECUSADOS não são reenviados sozinhos.
 */
export function processarFila<T extends { id: string }>(
  opcoes: OpcoesEnvio<T>
): Promise<ResultadoEnvioFila> {
  // a tela aberta e o envio automático usam a mesma fila: um espera o outro, nunca mandam juntos
  const chave = `${opcoes.fila.nome}:${opcoes.tenantId}`;
  const vez = (emAndamento.get(chave) ?? Promise.resolve()).then(() => enviarFila(opcoes));
  emAndamento.set(
    chave,
    vez.catch(() => undefined)
  );
  return vez;
}

async function enviarFila<T extends { id: string }>(
  opcoes: OpcoesEnvio<T>
): Promise<ResultadoEnvioFila> {
  const { fila, tenantId, enviar, somenteIds } = opcoes;
  const r: ResultadoEnvioFila = {
    enviados: 0,
    recusados: 0,
    parou: false,
    motivoParada: null,
    ultimaFalha: null,
  };
  for (const item of fila.ler(tenantId)) {
    if (somenteIds ? !somenteIds.includes(item.id) : item.situacao === 'RECUSADO') {
      continue;
    }
    if (!fila.ler(tenantId).some((i) => i.id === item.id)) {
      continue; // descartado enquanto os anteriores subiam
    }
    try {
      // eslint-disable-next-line no-await-in-loop
      await enviar(item.registro);
      fila.remover(tenantId, item.id);
      r.enviados += 1;
    } catch (err: any) {
      const c = classificarErro(err);
      if (c.tipo === 'ENTREGUE') {
        fila.remover(tenantId, item.id);
        r.enviados += 1;
        continue;
      }
      r.ultimaFalha = c;
      if (c.tipo === 'RECUSADO') {
        fila.atualizar(tenantId, item.id, {
          situacao: 'RECUSADO',
          ultimoErro: c.mensagem,
          regra: c.regra ?? null,
          tentativas: (item.tentativas || 0) + 1,
        });
        r.recusados += 1;
      } else {
        fila.atualizar(tenantId, item.id, {
          situacao: 'PENDENTE',
          ultimoErro: c.mensagem,
          tentativas: (item.tentativas || 0) + 1,
        });
        if (c.tipo !== 'DO_ITEM') {
          r.parou = true;
          r.motivoParada = c;
          break;
        }
      }
    }
  }
  return r;
}

/** Anexa o status HTTP ao erro do supabase-js para a classificação da fila (401, 429, 5xx...). */
export function lancarSeErro(res: { error: any; status?: number }): void {
  if (res.error) {
    throw Object.assign(res.error, { status: res.status });
  }
}
