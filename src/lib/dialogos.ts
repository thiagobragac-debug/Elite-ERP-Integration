/**
 * Diálogos do app chamáveis de qualquer lugar (inclusive fora de componente). O `ConfirmProvider`
 * registra quem desenha; sem ele (teste, tela fora do app) vale a caixa do navegador.
 */
export interface RotulosConfirmacao {
  confirmText?: string;
  cancelText?: string;
  variant?: 'danger' | 'warning' | 'primary';
}
type Confirmar = (mensagem: string, rotulos?: RotulosConfirmacao) => Promise<boolean>;
type Perguntar = (rotulo: string) => Promise<string | null>;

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
export const perguntar: Perguntar = (rotulo) =>
  desenharPergunta ? desenharPergunta(rotulo) : Promise.resolve(window.prompt(rotulo));
