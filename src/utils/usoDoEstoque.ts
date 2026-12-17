// PCT-02 · EST-26 — uso × limite de Estoque do plano (depósitos e produtos ativos).
// Os números vêm de fn_saas_uso_estoque; aqui só se decide o que mostrar.

export interface UsoDeUmItem {
  usados: number;
  limite: number;
  aviso: boolean;
}

export interface UsoDoEstoque {
  plano: string | null;
  depositos: UsoDeUmItem;
  produtos: UsoDeUmItem;
}

export interface LinhaDeUso {
  chave: 'depositos' | 'produtos';
  titulo: string;
  usados: number;
  /** 0 = sem limite no plano. */
  limite: number;
  percentual: number;
  /** ok = barra normal · aviso = 90% ou mais · cheio = no limite (novo cadastro é barrado). */
  situacao: 'ok' | 'aviso' | 'cheio' | 'ilimitado';
  texto: string;
}

const numero = (v: unknown): number => {
  const n = Number(v);
  return Number.isFinite(n) && n > 0 ? Math.floor(n) : 0;
};

const item = (v: unknown): UsoDeUmItem => {
  const o = (v ?? {}) as Record<string, unknown>;
  return { usados: numero(o.usados), limite: numero(o.limite), aviso: o.aviso === true };
};

/** Converte a resposta da função; devolve null quando não veio nada utilizável. */
export function lerUsoDoEstoque(dado: unknown): UsoDoEstoque | null {
  if (!dado || typeof dado !== 'object') {
    return null;
  }
  const o = dado as Record<string, unknown>;
  if (!o.depositos || !o.produtos) {
    return null;
  }
  return {
    plano: typeof o.plano === 'string' ? o.plano : null,
    depositos: item(o.depositos),
    produtos: item(o.produtos),
  };
}

const milhar = (n: number) => n.toLocaleString('pt-BR');

function linha(chave: LinhaDeUso['chave'], titulo: string, u: UsoDeUmItem): LinhaDeUso {
  if (u.limite <= 0) {
    return {
      chave,
      titulo,
      usados: u.usados,
      limite: 0,
      percentual: 0,
      situacao: 'ilimitado',
      texto: `${milhar(u.usados)} em uso · sem limite no seu plano`,
    };
  }
  const percentual = Math.min(100, Math.round((u.usados / u.limite) * 100));
  const situacao = u.usados >= u.limite ? 'cheio' : u.aviso ? 'aviso' : 'ok';
  const base = `${milhar(u.usados)} de ${milhar(u.limite)}`;
  const texto =
    situacao === 'cheio'
      ? `${base} · limite atingido: novos cadastros estão bloqueados. Mude de plano para cadastrar mais.`
      : situacao === 'aviso'
        ? `${base} · perto do limite. Mude de plano antes de bloquear novos cadastros.`
        : base;
  return { chave, titulo, usados: u.usados, limite: u.limite, percentual, situacao, texto };
}

export function linhasDeUso(uso: UsoDoEstoque): LinhaDeUso[] {
  return [
    linha('depositos', 'Depósitos', uso.depositos),
    linha('produtos', 'Produtos ativos', uso.produtos),
  ];
}

/** Só vale mostrar o bloco quando o plano limita alguma coisa. */
export const temLimite = (uso: UsoDoEstoque): boolean =>
  uso.depositos.limite > 0 || uso.produtos.limite > 0;
