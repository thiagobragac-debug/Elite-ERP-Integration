/**
 * FIN-18 (fase 1, sem custo): ler a linha digitável do boleto bancário e gerar o "PIX copia e cola".
 * Funções puras, sem rede.
 */

export interface BoletoLido {
  valor: number | null; // null quando o boleto não traz valor (pagador informa)
  vencimento: string | null; // AAAA-MM-DD; null quando o fator é zero (sem vencimento)
  codigoBarras: string;
}

const soDigitos = (t: string) => String(t || '').replace(/\D/g, '');

function dvModulo10(campo: string): number {
  let soma = 0;
  let peso = 2;
  for (let i = campo.length - 1; i >= 0; i--) {
    const p = Number(campo[i]) * peso;
    soma += p > 9 ? Math.floor(p / 10) + (p % 10) : p;
    peso = peso === 2 ? 1 : 2;
  }
  return (10 - (soma % 10)) % 10;
}

function dvModulo11Barras(base43: string): number {
  let soma = 0;
  let peso = 2;
  for (let i = base43.length - 1; i >= 0; i--) {
    soma += Number(base43[i]) * peso;
    peso = peso === 9 ? 2 : peso + 1;
  }
  const dv = 11 - (soma % 11);
  return dv === 0 || dv === 10 || dv === 11 ? 1 : dv;
}

/** Data a partir do fator de vencimento (base 07/10/1997; o fator volta a 1000 em 22/02/2025). */
export function vencimentoDoFator(fator: number, hoje: Date = new Date()): string | null {
  if (!fator) {
    return null;
  }
  const base = Date.UTC(1997, 9, 7);
  const dia = 86400000;
  const a = new Date(base + fator * dia);
  const b = new Date(base + (fator + 9000) * dia); // ciclo seguinte (fator reiniciado em 1000)
  const alvo = hoje.getTime();
  const escolhido = Math.abs(a.getTime() - alvo) <= Math.abs(b.getTime() - alvo) ? a : b;
  return escolhido.toISOString().slice(0, 10);
}

/** Módulo 11 dos boletos de arrecadação (resto 0 ou 1 = DV 0; resto 10 = DV 1). */
function dvModulo11Arrecadacao(campo: string): number {
  let soma = 0;
  let peso = 2;
  for (let i = campo.length - 1; i >= 0; i--) {
    soma += Number(campo[i]) * peso;
    peso = peso === 9 ? 2 : peso + 1;
  }
  const resto = soma % 11;
  return resto < 2 ? 0 : resto === 10 ? 1 : 11 - resto;
}

/** 48 dígitos (água, luz, impostos): 4 blocos de 11 + DV. O vencimento não vem no código. */
function lerArrecadacao(d: string): BoletoLido | null {
  if (d[0] !== '8' || !'6789'.includes(d[2])) {
    return null;
  }
  const dv = d[2] === '6' || d[2] === '7' ? dvModulo10 : dvModulo11Arrecadacao;
  let barras = '';
  for (let i = 0; i < 48; i += 12) {
    const bloco = d.slice(i, i + 11);
    if (dv(bloco) !== Number(d[i + 11])) {
      return null;
    }
    barras += bloco;
  }
  if (dv(barras.slice(0, 3) + barras.slice(4)) !== Number(barras[3])) {
    return null;
  }
  // identificador 6 e 8: valor em reais; 7 e 9: quantidade de referência (não é o valor)
  const cent = d[2] === '6' || d[2] === '8' ? Number(barras.slice(4, 15)) : 0;
  return { valor: cent > 0 ? cent / 100 : null, vencimento: null, codigoBarras: barras };
}

/**
 * Lê a linha digitável: 47 dígitos (boleto bancário) ou 48 (arrecadação). Devolve null se o tamanho
 * ou algum dígito verificador não bater (evita gravar um número digitado errado).
 */
export function lerLinhaDigitavel(texto: string, hoje: Date = new Date()): BoletoLido | null {
  const d = soDigitos(texto);
  if (d.length === 48) {
    return lerArrecadacao(d);
  }
  if (d.length !== 47) {
    return null;
  }
  const c1 = d.slice(0, 9);
  const c2 = d.slice(10, 20);
  const c3 = d.slice(21, 31);
  if (
    dvModulo10(c1) !== Number(d[9]) ||
    dvModulo10(c2) !== Number(d[20]) ||
    dvModulo10(c3) !== Number(d[31])
  ) {
    return null;
  }
  const dvGeral = Number(d[32]);
  const fatorValor = d.slice(33, 47);
  // código de barras: banco+moeda (4) + DV + fator/valor (14) + campo livre (25)
  const livre = d.slice(4, 9) + d.slice(10, 20) + d.slice(21, 31);
  const base43 = d.slice(0, 4) + fatorValor + livre;
  if (dvModulo11Barras(base43) !== dvGeral) {
    return null;
  }
  const valorCent = Number(fatorValor.slice(4));
  return {
    valor: valorCent > 0 ? valorCent / 100 : null,
    vencimento: vencimentoDoFator(Number(fatorValor.slice(0, 4)), hoje),
    codigoBarras: d.slice(0, 4) + String(dvGeral) + fatorValor + livre,
  };
}

/** CRC16/CCITT-FALSE exigido pelo BR Code do PIX. */
export function crc16(texto: string): string {
  let crc = 0xffff;
  for (let i = 0; i < texto.length; i++) {
    crc ^= texto.charCodeAt(i) << 8;
    for (let b = 0; b < 8; b++) {
      crc = crc & 0x8000 ? ((crc << 1) ^ 0x1021) & 0xffff : (crc << 1) & 0xffff;
    }
  }
  return crc.toString(16).toUpperCase().padStart(4, '0');
}

const tlv = (id: string, valor: string) => id + String(valor.length).padStart(2, '0') + valor;

const semAcento = (t: string) =>
  t
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .replace(/[^A-Za-z0-9 ]/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();

/** PIX estático "copia e cola" (BR Code). Chave, nome do favorecido e valor; a cidade é opcional. */
export function gerarPixCopiaECola(p: {
  chave: string;
  nome: string;
  valor?: number | null;
  cidade?: string;
  txid?: string;
}): string {
  const chave = p.chave.trim();
  if (!chave) {
    throw new Error('Cadastre a chave PIX do fornecedor.');
  }
  const conta = tlv('00', 'br.gov.bcb.pix') + tlv('01', chave);
  const corpo =
    tlv('00', '01') +
    tlv('26', conta) +
    tlv('52', '0000') +
    tlv('53', '986') +
    (p.valor && p.valor > 0 ? tlv('54', p.valor.toFixed(2)) : '') +
    tlv('58', 'BR') +
    tlv('59', (semAcento(p.nome) || 'FAVORECIDO').slice(0, 25)) +
    tlv('60', (semAcento(p.cidade || '') || 'BRASIL').slice(0, 15)) +
    tlv('62', tlv('05', (p.txid || '***').replace(/[^A-Za-z0-9]/g, '').slice(0, 25) || '***'));
  const semCrc = `${corpo}6304`;
  return semCrc + crc16(semCrc);
}
