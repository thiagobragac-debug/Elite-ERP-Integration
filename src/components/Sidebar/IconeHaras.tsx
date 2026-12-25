import React from 'react';

/** Ferradura: a biblioteca de ícones não tem uma. Mesmo traço dos outros ícones do menu. */
export const IconeHaras: React.FC<{ size?: number; className?: string }> = ({
  size = 24,
  className,
}) => (
  <svg
    width={size}
    height={size}
    viewBox="0 0 24 24"
    fill="none"
    stroke="currentColor"
    strokeWidth={2}
    strokeLinecap="round"
    strokeLinejoin="round"
    className={className}
    aria-hidden="true"
  >
    <path d="M7 3c-3 3-4 8-3 12l1 5h4l-1-6c-1-4 1-7 4-7s5 3 4 7l-1 6h4l1-5c1-4 0-9-3-12" />
  </svg>
);
