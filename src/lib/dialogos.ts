/**
 * Diálogos do app chamáveis de qualquer lugar (inclusive fora de componente). O `ConfirmProvider`
 * registra quem desenha; sem ele (teste, tela fora do app) vale a caixa do navegador.
 */
type Confirmar = (mensagem: string) => Promise<boolean>;
type Perguntar = (rotulo: string) => Promise<string | null>;

let desenharConfirmacao: Confirmar | null = null;
let desenharPergunta: Perguntar | null = null;

export function registrarDialogos(c: Confirmar | null, p: Perguntar | null): void {
  desenharConfirmacao = c;
  desenharPergunta = p;
}

export const confirmar: Confirmar = (mensagem) =>
  desenharConfirmacao ? desenharConfirmacao(mensagem) : Promise.resolve(window.confirm(mensagem));

/** null = a pessoa cancelou. */
export const perguntar: Perguntar = (rotulo) =>
  desenharPergunta ? desenharPergunta(rotulo) : Promise.resolve(window.prompt(rotulo));
