// Regras de senha da organização (aba Segurança › "Política de senha").
// A mesma função vale para quem define a senha pelo convite, para quem a troca no Meu Perfil e para o cadastro.

export interface PoliticaSenha {
  min_8_chars: boolean;
  special_chars: boolean;
  num_letters: boolean;
}

/** Quando a organização ainda não configurou nada, vale o padrão do banco (tudo ligado). */
export const POLITICA_SENHA_PADRAO: PoliticaSenha = {
  min_8_chars: true,
  special_chars: true,
  num_letters: true,
};

/** Piso do próprio Supabase Auth: mesmo com "mínimo de 8" desligado, não aceitamos menos de 6. */
const MINIMO_ABSOLUTO = 6;

export const normalizarPolitica = (bruta: unknown): PoliticaSenha => {
  const p = (bruta ?? {}) as Partial<PoliticaSenha>;
  return {
    min_8_chars: p.min_8_chars ?? POLITICA_SENHA_PADRAO.min_8_chars,
    special_chars: p.special_chars ?? POLITICA_SENHA_PADRAO.special_chars,
    num_letters: p.num_letters ?? POLITICA_SENHA_PADRAO.num_letters,
  };
};

/** Devolve o que falta na senha, em português, uma frase por regra. Lista vazia = senha aceita. */
export const validarSenha = (
  senha: string,
  politica: PoliticaSenha = POLITICA_SENHA_PADRAO
): string[] => {
  const problemas: string[] = [];
  const minimo = politica.min_8_chars ? 8 : MINIMO_ABSOLUTO;
  if (senha.length < minimo) {
    problemas.push(`Use pelo menos ${minimo} caracteres.`);
  }
  if (politica.num_letters && !(/[A-Za-zÀ-ÿ]/.test(senha) && /\d/.test(senha))) {
    problemas.push('Misture letras e números.');
  }
  if (politica.special_chars && !/[^A-Za-z0-9À-ÿ\s]/.test(senha)) {
    problemas.push('Inclua pelo menos um caractere especial (por exemplo ! @ # $ %).');
  }
  return problemas;
};

/** Frase curta com as exigências ligadas, para mostrar sob o campo de senha. */
export const descreverPolitica = (politica: PoliticaSenha): string => {
  const partes = [`mínimo de ${politica.min_8_chars ? 8 : MINIMO_ABSOLUTO} caracteres`];
  if (politica.num_letters) {
    partes.push('letras e números');
  }
  if (politica.special_chars) {
    partes.push('um caractere especial');
  }
  return partes.join(', ');
};
