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

/**
 * Lê a linha digitável de 47 dígitos (boleto bancário). Devolve null se não tiver 47 dígitos ou se
 * algum dígito verificador não bater (evita preencher valor e vencimento com um número digitado errado).
 * Boletos de arrecadação (48 dígitos: água, luz, impostos) não são lidos nesta fase.
 */
export function lerLinhaDigitavel(texto: string, hoje: Date = new Date()): BoletoLido | null {
  const d = soDigitos(texto);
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
