/**
 * Diálogos do app chamáveis de qualquer lugar (inclusive fora de componente). O `ConfirmProvider`
 * registra quem desenha; sem ele (teste, tela fora do app) vale a caixa do navegador.
 */
interface RotulosConfirmacao {
  confirmText?: string;
  cancelText?: string;
  variant?: 'danger' | 'warning' | 'primary';
}
type Confirmar = (mensagem: string, rotulos?: RotulosConfirmacao) => Promise<boolean>;
interface OpcoesPergunta {
  titulo?: string;
  rotulo?: string;
  /** menos que isso não habilita o botão */
  minimo?: number;
  confirmar?: string;
  cancelar?: string;
}
type Perguntar = (rotulo: string, opcoes?: OpcoesPergunta) => Promise<string | null>;

let desenharConfirmacao: Confirmar | null = null;
let desenharPergunta: Perguntar | null = null;

export function registrarDialogos(c: Confirmar | null, p: Perguntar | null): void {
  desenharConfirmacao = c;
  desenharPergunta = p;
}

export const confirmar: Confirmar = (mensagem, rotulos) =>
  desenharConfirmacao
    ? desenharConfirmacao(mensagem, rotulos)
    : Promise.resolve(window.confirm(mensagem));

/** null = a pessoa cancelou. */
export const perguntar: Perguntar = (rotulo, opcoes) =>
  desenharPergunta ? desenharPergunta(rotulo, opcoes) : Promise.resolve(window.prompt(rotulo));
