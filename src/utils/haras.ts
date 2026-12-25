/** Nome do módulo no plano e no adicional (metadata.module_id). Igual a fn_haras_ativo, no banco. */
export const MODULO_HARAS = 'Haras';

export type UsoDoCavalo = 'lida' | 'criacao';

export const NOME_DO_USO: Record<UsoDoCavalo, string> = { lida: 'Lida', criacao: 'Criação' };

interface ContaComPlano {
  plano?: string | null;
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  plan_details?: any;
}

/**
 * A conta contratou o Haras? É pago à parte: plano sem lista de módulos, ou marcado como "sem restrição", NÃO inclui.
 */
export const harasContratado = (conta?: ContaComPlano | null): boolean => {
  const { modulos_adicionais: adicionais, modules } = conta?.plan_details ?? {};
  return [adicionais, modules].some((m) => Array.isArray(m) && m.includes(MODULO_HARAS));
};

/** Vazio = ainda não separado, e vale como Lida (igual ao banco). */
export const usoDoCavalo = (uso?: string | null): UsoDoCavalo =>
  uso === 'criacao' ? 'criacao' : 'lida';

/** Sugestão do primeiro acesso: quem está em reprodução, ou não tem função e já tem registro, vai para a Criação. */
export const usoSugerido = (a: {
  haras_uso?: string | null;
  funcao?: string | null;
  registro_associacao?: string | null;
}): UsoDoCavalo => {
  if (a.haras_uso) {
    return usoDoCavalo(a.haras_uso);
  }
  return a.funcao === 'Reprodução' || (!a.funcao && !!a.registro_associacao) ? 'criacao' : 'lida';
};
