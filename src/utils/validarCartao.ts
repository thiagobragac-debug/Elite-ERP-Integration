// Conferência dos dados do cartão ANTES de enviar: erro de digitação aparece na hora, em português,
// sem ir ao processador de pagamento. Nada aqui é enviado nem guardado.

export interface CartaoDigitado {
  numero: string;
  nome: string;
  validade: string; // MM/AA
  cvv: string;
  telefone: string;
  cep: string;
  rua: string;
  numero_end: string;
  bairro: string;
  cidade: string;
  uf: string;
}

/** Algoritmo de Luhn: pega número de cartão digitado errado. */
export function luhnValido(numero: string): boolean {
  const d = numero.replace(/\D/g, '');
  if (d.length < 13 || d.length > 19) {
    return false;
  }
  let soma = 0;
  for (let i = 0; i < d.length; i++) {
    let n = Number(d[d.length - 1 - i]);
    if (i % 2 === 1) {
      n *= 2;
      if (n > 9) {
        n -= 9;
      }
    }
    soma += n;
  }
  return soma % 10 === 0;
}

/** Devolve a primeira mensagem de erro (em português) ou null se tudo estiver certo. */
export function validarCartao(c: CartaoDigitado, hoje: Date = new Date()): string | null {
  if (!luhnValido(c.numero)) {
    return 'Número do cartão inválido. Confira os dígitos.';
  }
  if (c.nome.trim().split(/\s+/).filter(Boolean).length < 2) {
    return 'Digite o nome completo, como está impresso no cartão.';
  }
  const [mm, aa] = c.validade.split('/');
  const mes = Number(mm);
  const ano = 2000 + Number(aa);
  if (!mm || !aa || aa.length !== 2 || mes < 1 || mes > 12) {
    return 'Validade inválida. Use o formato MM/AA.';
  }
  const fimDoMes = new Date(ano, mes, 0, 23, 59, 59);
  if (fimDoMes < hoje) {
    return 'Cartão vencido. Confira a validade ou use outro cartão.';
  }
  const cvv = c.cvv.replace(/\D/g, '');
  if (cvv.length < 3 || cvv.length > 4) {
    return 'Código de segurança inválido. São 3 ou 4 dígitos no verso do cartão.';
  }
  const fone = c.telefone.replace(/\D/g, '').replace(/^55(?=\d{10,11}$)/, '');
  if (fone.length !== 10 && fone.length !== 11) {
    return 'Informe o celular com DDD, por exemplo (11) 99999-8888.';
  }
  if (c.cep.replace(/\D/g, '').length !== 8) {
    return 'CEP inválido. São 8 dígitos.';
  }
  if (!c.numero_end.trim()) {
    return 'Informe o número do endereço de cobrança.';
  }
  if (!c.rua.trim() || !c.bairro.trim() || !c.cidade.trim() || !/^[A-Za-z]{2}$/.test(c.uf.trim())) {
    return 'Complete o endereço de cobrança (rua, bairro, cidade e UF).';
  }
  return null;
}
