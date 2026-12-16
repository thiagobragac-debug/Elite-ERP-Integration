// UX-08: mensagens de erro que o usuário entende. Nunca repassar `error.message` do Postgres/Auth direto.

let assinaturaSemEscrita = false;

/** O TenantContext avisa aqui quando a assinatura não permite gravar (teste vencido, consulta, suspensa). */
export function definirAssinaturaSemEscrita(valor: boolean): void {
  assinaturaSemEscrita = valor;
}

export const assinaturaEstaSemEscrita = () => assinaturaSemEscrita;

const FRASE_ASSINATURA = ' Regularize em Administração › Assinatura.';

interface ErroLike {
  message?: unknown;
  code?: unknown;
  hint?: unknown;
  details?: unknown;
  status?: unknown;
  name?: unknown;
}

const REGRAS: { teste: RegExp; msg: (semEscrita: boolean) => string }[] = [
  {
    teste: /row[- ]level security|violates row-level|permission denied|insufficient[_ ]privilege/i,
    msg: (semEscrita) =>
      semEscrita
        ? `Você não tem permissão para esta ação, ou sua assinatura está em modo consulta.${
            FRASE_ASSINATURA
          }`
        : 'Você não tem permissão para esta ação, ou sua assinatura está em modo consulta.',
  },
  { teste: /invalid login credentials/i, msg: () => 'E-mail ou senha incorretos.' },
  {
    teste: /email not confirmed/i,
    msg: () => 'Confirme seu e-mail pelo link que enviamos.',
  },
  {
    teste: /duplicate key|already exists|unique constraint/i,
    msg: () => 'Já existe um registro com esses dados.',
  },
  {
    teste: /foreign key|violates foreign key/i,
    msg: () => 'Este registro está em uso e não pode ser excluído.',
  },
  {
    teste: /PERIOD_CLOSED|PERIODO_FECHADO|periodo.*fechado/i,
    msg: () => 'Este período já foi fechado. Peça a reabertura a quem administra o sistema.',
  },
  {
    teste: /AUTO_LOCKED/i,
    msg: () => 'Este registro está travado e não pode mais ser alterado.',
  },
  {
    teste: /JSON object requested, multiple \(or no\) rows|PGRST116/i,
    msg: () => 'Registro não encontrado.',
  },
  {
    teste: /failed to fetch|networkerror|network request failed|load failed|timeout/i,
    msg: () => 'Sem conexão. Tente de novo.',
  },
  {
    teste: /jwt expired|invalid jwt|refresh token/i,
    msg: () => 'Sua sessão expirou. Entre de novo.',
  },
];

const POR_CODIGO: Record<string, (semEscrita: boolean) => string> = {
  '42501': REGRAS[0].msg,
  '23505': () => 'Já existe um registro com esses dados.',
  '23503': () => 'Este registro está em uso e não pode ser excluído.',
  PGRST116: () => 'Registro não encontrado.',
};

function textoDe(err: unknown): string {
  if (typeof err === 'string') {
    return err;
  }
  const e = (err ?? {}) as ErroLike;
  return [e.message, e.details, e.hint].filter((x) => typeof x === 'string').join(' ');
}

/**
 * Traduz um erro do Supabase/Postgres/Auth/rede para uma frase em português.
 * Se não reconhece, devolve `padrao` (nunca a mensagem técnica).
 * Mensagens que o próprio sistema escreveu (RAISE com texto em português) passam como estão.
 */
export function mensagemAmigavel(
  err: unknown,
  padrao = 'Não foi possível concluir. Tente de novo.'
): string {
  const e = (err ?? {}) as ErroLike;
  const codigo = typeof e.code === 'string' ? e.code : '';
  if (codigo && POR_CODIGO[codigo]) {
    return POR_CODIGO[codigo](assinaturaSemEscrita);
  }
  const texto = textoDe(err);
  for (const r of REGRAS) {
    if (r.teste.test(texto)) {
      return r.msg(assinaturaSemEscrita);
    }
  }
  // Texto escrito pelo próprio sistema (em português, sem cara de erro técnico) fica.
  const msg = typeof e.message === 'string' ? e.message : typeof err === 'string' ? err : '';
  if (
    msg &&
    /[áàâãéêíóôõúçÁÉÍÓÚÇ]|\s(não|nao|já|ja|deve|precisa)\s/i.test(msg) &&
    !/\b(pg|sql|relation|column|constraint)\b/i.test(msg)
  ) {
    return msg;
  }
  return padrao;
}
