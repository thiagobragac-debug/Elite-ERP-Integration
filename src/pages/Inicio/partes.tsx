import React from 'react';

/** Marca do Tauze desenhada na página: não troca de imagem depois de carregar. */
export const Marca: React.FC<{ tamanho?: number }> = ({ tamanho = 28 }) => (
  <svg
    viewBox="0 40 401 316"
    width={tamanho}
    height={Math.round(tamanho * 0.79)}
    aria-hidden="true"
    className="ini-marca-svg"
  >
    <path d="M4 46C10 72 40 102 80 101L125 101C165 101 193 130 193 165L193 350C165 335 149 312 149 285L149 200C149 175 132 161 105 160C85 159 70 157 55 151C15 134 -2 100 4 46Z" />
    <path d="M397 46C391 72 361 102 321 101L276 101C236 101 208 130 208 165L208 350C236 335 252 312 252 285L252 200C252 175 269 161 296 160C316 159 331 157 346 151C386 134 403 100 397 46Z" />
  </svg>
);

/** Brinco de identificação, como o que o animal leva na orelha. */
export const Brinco: React.FC<{ numero: string }> = ({ numero }) => (
  <svg
    viewBox="0 0 150 176"
    className="ini-brinco"
    role="img"
    aria-label={`Brinco número ${numero}`}
  >
    <path
      className="ini-brinco-corpo"
      d="M60 6h30a10 10 0 0 1 10 10v22c0 9 6 13 16 17 16 6 26 18 26 36v63a14 14 0 0 1-14 14H22a14 14 0 0 1-14-14V91c0-18 10-30 26-36 10-4 16-8 16-17V16A10 10 0 0 1 60 6Z"
    />
    <circle className="ini-brinco-furo" cx="75" cy="27" r="9" />
    <text x="75" y="136" textAnchor="middle">
      {numero}
    </text>
  </svg>
);

interface TelaProps {
  arquivo: string;
  largura: number;
  altura: number;
  alt: string;
  celular?: { arquivo: string; largura: number; altura: number };
  urgente?: boolean;
  legenda?: React.ReactNode;
  className?: string;
}

/** Foto de uma tela do sistema. No celular, usa a foto da mesma tela tirada num celular. */
export const Tela: React.FC<TelaProps> = ({
  arquivo,
  largura,
  altura,
  alt,
  celular,
  urgente,
  legenda,
  className = '',
}) => (
  <figure className={`ini-tela ${className}`}>
    <picture>
      {celular && (
        <source
          media="(max-width: 700px)"
          srcSet={`/telas/${celular.arquivo}.webp`}
          width={celular.largura}
          height={celular.altura}
        />
      )}
      <img
        src={`/telas/${arquivo}.webp`}
        width={largura}
        height={altura}
        alt={alt}
        loading={urgente ? 'eager' : 'lazy'}
        decoding="async"
        {...(urgente ? { fetchPriority: 'high' as const } : {})}
      />
    </picture>
    {className === 'ini-larga' && <p className="ini-arraste">Arraste a foto para o lado.</p>}
    {legenda && <figcaption>{legenda}</figcaption>}
  </figure>
);
