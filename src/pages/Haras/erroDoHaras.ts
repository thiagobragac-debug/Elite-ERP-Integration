import { traduzErroEstoque } from '../../lib/estoqueErros';
import { mensagemAmigavel } from '../../utils/erros';

/** O Haras baixa sêmen do Estoque: a recusa do saldo chega com um código na frente, que não é para o usuário ler. */
export const erroDoHaras = (erro: unknown): string => {
  const bruto = erro as { message?: string } | null;
  if (!bruto?.message) {
    return mensagemAmigavel(erro);
  }
  const texto = traduzErroEstoque(bruto.message);
  if (texto === bruto.message) {
    return mensagemAmigavel(erro);
  }
  return texto.charAt(0).toUpperCase() + texto.slice(1);
};
