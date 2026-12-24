/**
 * Página pedida antes do login (UX-22). Quando a sessão vence ou falha por um instante, o app passa por /login; sem
 * guardar o endereço, a pessoa caía sempre no painel. Fica só nesta aba (sessionStorage).
 */
const CHAVE = 'tauze:destino-apos-login';
const FORA = [
  '/login',
  '/cadastro',
  '/definir-senha',
  '/mfa-enroll',
  '/onboarding',
  '/select-role',
];

let ultimoUsuario: string | null = null;

/** Quem estava logado nesta aba: a página dele não pode abrir para a próxima pessoa que entrar. */
export function anotarUsuario(id: string): void {
  ultimoUsuario = id;
}

export function guardarDestino(caminho: string): void {
  const interno = caminho.startsWith('/') && !caminho.startsWith('//');
  if (!interno || caminho === '/' || FORA.some((f) => caminho.startsWith(f))) {
    return;
  }
  try {
    sessionStorage.setItem(CHAVE, JSON.stringify({ caminho, usuario: ultimoUsuario }));
  } catch {
    // sem armazenamento, segue para a página inicial de sempre
  }
}

/** Endereço guardado para este usuário, ou null. Não apaga: ver `esquecerDestino`. */
export function lerDestino(usuario: string): string | null {
  try {
    const d = JSON.parse(sessionStorage.getItem(CHAVE) ?? 'null');
    if (typeof d?.caminho !== 'string' || (d.usuario && d.usuario !== usuario)) {
      return null;
    }
    return d.caminho;
  } catch {
    return null;
  }
}

export function esquecerDestino(): void {
  try {
    sessionStorage.removeItem(CHAVE);
  } catch {
    // nada a apagar
  }
}
