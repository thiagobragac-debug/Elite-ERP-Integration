/**
 * Rascunho dos formulários (UX-11): fica no aparelho mesmo se o celular encerrar o aplicativo, vale 7 dias e é
 * de uma pessoa numa fazenda. Quem troca de fazenda não recebe o lote ou o pasto da outra; quem sai da conta
 * não deixa nada para o próximo usuário (`limparCachesDeLeitura`).
 */
const PREFIXO = 'tauze_draft_';
const VALIDADE_MS = 7 * 24 * 60 * 60 * 1000;

export interface Rascunho<T = unknown> {
  data: T;
  savedAt: string;
}

let dono = { usuario: '', fazenda: '' };

/** Chamado pelo TenantContext quando muda a pessoa ou a fazenda aberta. */
export function definirDonoDosRascunhos(novo: {
  usuario?: string | null;
  fazenda?: string | null;
}) {
  dono = { usuario: novo.usuario ?? '', fazenda: novo.fazenda ?? 'todas' };
}

/** Chave completa: formulário (já com a empresa), pessoa e fazenda. */
export const chaveDoRascunho = (chave: string): string =>
  `${PREFIXO}${chave}|${dono.usuario}|${dono.fazenda}`;

/** Rascunhos gravados desde que o aplicativo abriu e ainda não encerrados pela pessoa. */
const emAndamento = new Set<string>();

export function lerRascunho<T>(chaveCompleta: string): Rascunho<T> | null {
  try {
    const bruto = localStorage.getItem(chaveCompleta);
    if (!bruto) {
      return null;
    }
    const r = JSON.parse(bruto) as Rascunho<T>;
    const idade = Date.now() - new Date(r.savedAt).getTime();
    if (!r.data || !(idade <= VALIDADE_MS)) {
      apagarRascunho(chaveCompleta);
      return null;
    }
    return r;
  } catch {
    apagarRascunho(chaveCompleta);
    return null;
  }
}

/** `encerrado`: a pessoa escolheu "Sair e guardar"; a tela não reabre o formulário sozinha. */
export function guardarRascunho(chaveCompleta: string, data: unknown, encerrado = false): void {
  try {
    localStorage.setItem(
      chaveCompleta,
      JSON.stringify({ data, savedAt: new Date().toISOString() })
    );
    if (encerrado) {
      emAndamento.delete(chaveCompleta);
    } else {
      emAndamento.add(chaveCompleta);
    }
  } catch {
    // aparelho sem espaço ou armazenamento bloqueado: segue sem rascunho
  }
}

export function apagarRascunho(chaveCompleta: string): void {
  emAndamento.delete(chaveCompleta);
  try {
    localStorage.removeItem(chaveCompleta);
  } catch {
    // armazenamento bloqueado
  }
}

/** Trocou de tela no meio do preenchimento: ao voltar, a página reabre o formulário, que então pergunta. */
export function interrompidoAgora(chave: string): boolean {
  const c = chaveDoRascunho(chave);
  return emAndamento.has(c) && lerRascunho(c) !== null;
}

export function apagarTodosOsRascunhos(): void {
  emAndamento.clear();
  try {
    Object.keys(localStorage)
      .filter((k) => k.startsWith(PREFIXO))
      .forEach((k) => localStorage.removeItem(k));
  } catch {
    // armazenamento bloqueado
  }
}

/** "hoje às 14:32", "ontem às 08:10", "em 21/12 às 17:05" */
export function quandoFoi(iso: string, agora = new Date()): string {
  const d = new Date(iso);
  const hora = d.toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' });
  const dia = (x: Date) => new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime();
  const dias = Math.round((dia(agora) - dia(d)) / 86_400_000);
  if (dias <= 0) {
    return `hoje às ${hora}`;
  }
  if (dias === 1) {
    return `ontem às ${hora}`;
  }
  return `em ${d.toLocaleDateString('pt-BR', { day: '2-digit', month: '2-digit' })} às ${hora}`;
}
