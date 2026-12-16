// Leitura de código de barras (EAN/UPC) do estoque: regras puras, sem DOM.
// O leitor por câmera usa o BarcodeDetector do navegador (Chrome, Edge, Android); onde ele não
// existe (Safari do iPhone, Firefox), a tela cai para digitação ou leitor USB (que digita o código
// e termina com Enter).

export interface ItemComCodigo {
  ean?: string | null;
  codigo?: string | null;
}

// Tira espaços e separadores (. - _ /) e põe em maiúsculas: vale para EAN, UPC, GTIN e para o
// código interno do cadastro ('SAL-01' e 'sal 01' são o mesmo).
export function normalizarCodigo(bruto: string | null | undefined): string {
  const texto = String(bruto ?? '').trim();
  if (!texto) {
    return '';
  }
  return texto.replace(/[\s.\-_/]/g, '').toUpperCase();
}

// Dígito verificador GTIN (8, 12, 13 e 14 dígitos).
export function eanValido(codigo: string): boolean {
  const c = normalizarCodigo(codigo);
  if (!/^\d+$/.test(c) || ![8, 12, 13, 14].includes(c.length)) {
    return false;
  }
  const digitos = c.split('').map(Number);
  const verificador = digitos.pop() as number;
  let soma = 0;
  for (let i = digitos.length - 1, peso = 3; i >= 0; i--, peso = peso === 3 ? 1 : 3) {
    soma += digitos[i] * peso;
  }
  return (10 - (soma % 10)) % 10 === verificador;
}

// UPC-A (12) e EAN-13 com zero à esquerda são o mesmo produto; ignora zeros à esquerda.
function chaveNumerica(codigo: string): string {
  return /^\d+$/.test(codigo) ? codigo.replace(/^0+/, '') : codigo;
}

export function codigosIguais(a: string | null | undefined, b: string | null | undefined): boolean {
  const x = normalizarCodigo(a);
  const y = normalizarCodigo(b);
  if (!x || !y) {
    return false;
  }
  return chaveNumerica(x) === chaveNumerica(y);
}

// Acha o item pelo EAN ou pelo código interno. Devolve o primeiro encontrado.
export function acharPorCodigo<T extends ItemComCodigo>(
  lista: T[],
  codigoLido: string | null | undefined
): T | undefined {
  const codigo = normalizarCodigo(codigoLido);
  if (!codigo) {
    return undefined;
  }
  return (
    lista.find((i) => codigosIguais(i.ean, codigo)) ??
    lista.find((i) => codigosIguais(i.codigo, codigo))
  );
}

interface DetectorDeCodigo {
  detect(fonte: CanvasImageSource): Promise<Array<{ rawValue: string }>>;
}
type ConstrutorDetector = new (opcoes?: { formats?: string[] }) => DetectorDeCodigo;

export const FORMATOS_ESTOQUE = [
  'ean_13',
  'ean_8',
  'upc_a',
  'upc_e',
  'code_128',
  'code_39',
  'itf',
  'qr_code',
];

export function construtorDetector(): ConstrutorDetector | undefined {
  if (typeof window === 'undefined') {
    return undefined;
  }
  return (window as unknown as { BarcodeDetector?: ConstrutorDetector }).BarcodeDetector;
}

// Câmera só funciona em contexto seguro (https ou localhost) e com BarcodeDetector.
export function suportaLeituraPorCamera(): boolean {
  if (typeof navigator === 'undefined') {
    return false;
  }
  return !!construtorDetector() && !!navigator.mediaDevices?.getUserMedia;
}

export type MensagemLeitura = { tipo: 'achou' | 'nao_cadastrado' | 'vazio'; codigo: string };

// Resume o resultado de uma leitura para a tela (mensagem e aviso).
export function resultadoDaLeitura<T extends ItemComCodigo>(
  lista: T[],
  codigoLido: string
): { item?: T; mensagem: MensagemLeitura } {
  const codigo = normalizarCodigo(codigoLido);
  if (!codigo) {
    return { mensagem: { tipo: 'vazio', codigo } };
  }
  const item = acharPorCodigo(lista, codigo);
  return item
    ? { item, mensagem: { tipo: 'achou', codigo } }
    : { mensagem: { tipo: 'nao_cadastrado', codigo } };
}
