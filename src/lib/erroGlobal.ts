import toast from 'react-hot-toast';
import { assinaturaEstaSemEscrita } from '../utils/erros';
import { SERVIDOR_DEMOROU } from './tempoEsgotado';

const SEM_PERMISSAO = () =>
  `seu perfil não tem permissão para esta ação, ou sua assinatura está em modo consulta.${
    assinaturaEstaSemEscrita() ? ' Regularize em Administração › Assinatura.' : ''
  }`;

/** Troca trechos técnicos de erro do banco/rede por texto que o usuário entende. */
export function traduzMensagemTecnica(texto: string): string {
  const regras: [RegExp, string | ((m: RegExpMatchArray) => string)][] = [
    // Período contábil: o servidor já manda a frase em português depois do código.
    [/(PERIOD_CLOSED|AUTO_LOCKED):\s*/gi, ''],
    [
      /^\s*(PERIOD_CLOSED|AUTO_LOCKED|PERIODO_FECHADO)\s*$/i,
      'O período contábil dessa data está fechado. Reabra o período em Administração para alterar.',
    ],
    [/new row violates row-level security policy.*$/is, () => SEM_PERMISSAO()],
    [/permission denied for .*$/is, () => SEM_PERMISSAO()],
    [/invalid login credentials/i, 'e-mail ou senha incorretos.'],
    [/email not confirmed/i, 'confirme seu e-mail pelo link que enviamos.'],
    [/duplicate key value violates unique constraint.*$/is, 'já existe um registro igual a este.'],
    [
      /null value in column "([^"]+)".*$/is,
      (m) => `falta preencher o campo obrigatório "${m[1].replace(/_/g, ' ')}".`,
    ],
    [
      /update or delete on table .* violates foreign key constraint.*$/is,
      'o registro está em uso em outro lugar e não pode ser removido.',
    ],
    [
      /insert or update on table .* violates foreign key constraint.*$/is,
      'um dos cadastros ligados não existe mais.',
    ],
    [
      /violates check constraint.*$/is,
      'algum valor informado não é aceito (confira quantidades, valores e datas).',
    ],
    [/invalid input syntax for type (\w+).*$/is, 'um dos campos tem um valor em formato inválido.'],
    [/canceling statement due to.*$/is, SERVIDOR_DEMOROU],
    [/JWT expired.*$/is, 'sua sessão expirou. Entre novamente.'],
    [
      /(Failed to fetch|NetworkError when attempting to fetch resource).*$/is,
      'sem conexão com o servidor. Tente de novo em instantes.',
    ],
  ];
  let saida = texto;
  for (const [re, troca] of regras) {
    saida = saida.replace(re, (...args) => {
      const m = args.slice(0, -2) as unknown as RegExpMatchArray;
      return typeof troca === 'function' ? troca(m) : troca;
    });
  }
  return saida;
}

let instalado = false;

/** Faz todo toast.error do sistema passar pelo tradutor (uma vez, na inicialização). */
export function instalarTradutorDeErros(): void {
  if (instalado) {
    return;
  }
  instalado = true;
  const original = toast.error.bind(toast);
  toast.error = ((mensagem: unknown, opcoes?: unknown) =>
    original(
      typeof mensagem === 'string' ? traduzMensagemTecnica(mensagem) : (mensagem as never),
      opcoes as never
    )) as typeof toast.error;
}
