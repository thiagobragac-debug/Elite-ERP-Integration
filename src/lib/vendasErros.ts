import { traduzErroEstoque } from './estoqueErros';
import { foiTempoEsgotado, SERVIDOR_DEMOROU } from './tempoEsgotado';

/** Traduz erros técnicos do banco nas telas de Vendas para algo que o usuário entenda. */
export function traduzErroVendas(err: unknown): string {
  const e = err as { message?: string; code?: string } | null;
  const m = e?.message || '';
  const code = e?.code || '';
  if (foiTempoEsgotado(e)) {
    return SERVIDOR_DEMOROU;
  }
  if (code === '42501' || /row-level security|permission denied/i.test(m)) {
    return 'seu perfil não tem permissão para esta ação em Vendas.';
  }
  if (code === '23503' || /violates foreign key/i.test(m)) {
    return /delete|still referenced/i.test(m)
      ? 'o registro já está sendo usado em outro lugar (nota, título ou contrato) e não pode ser removido.'
      : 'um dos cadastros ligados (cliente, produto, contrato) não existe mais.';
  }
  if (/uq_parceiros_documento_tenant/.test(m)) {
    return 'já existe um cadastro com este CPF/CNPJ (cliente ou fornecedor).';
  }
  if (code === '23505' || /duplicate key/i.test(m)) {
    return 'já existe um registro igual a este (número, chave ou vínculo repetido).';
  }
  if (code === '23502' || /null value in column/i.test(m)) {
    const col = /column "([^"]+)"/.exec(m)?.[1];
    return col
      ? `falta preencher o campo obrigatório "${col.replace(/_/g, ' ')}".`
      : 'falta preencher um campo obrigatório.';
  }
  if (code === '23514' || /violates check constraint/i.test(m)) {
    return 'algum valor informado não é aceito (confira quantidades, valores e datas).';
  }
  if (/Failed to fetch|NetworkError|network/i.test(m)) {
    return 'sem conexão com o servidor. Tente de novo em instantes.';
  }
  return traduzErroEstoque(m || undefined);
}
