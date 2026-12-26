import { describe, expect, it } from 'vitest';
import { render } from '@testing-library/react';
import { renderMarkdownMinimo, slugDaAjuda } from './markdownMinimo';

describe('markdownMinimo', () => {
  it('renderiza títulos, listas e negrito sem HTML cru', () => {
    const { container } = render(
      <div>{renderMarkdownMinimo('# Oi\n\n1. **um**\n2. dois\n\n- a\n\n<script>x</script>')}</div>
    );
    expect(container.querySelector('h4')?.textContent).toBe('Oi');
    expect(container.querySelectorAll('ol li')).toHaveLength(2);
    expect(container.querySelector('strong')?.textContent).toBe('um');
    expect(container.querySelector('script')).toBeNull();
    expect(container.textContent).toContain('<script>x</script>');
  });
  it('escolhe o artigo pela rota', () => {
    expect(slugDaAjuda('/rebanho/animal/1')).toBe('rebanho');
    expect(slugDaAjuda('/admin/usuarios')).toBe('admin');
    expect(slugDaAjuda('/')).toBe('inicio');
    expect(slugDaAjuda('/rebanho/campo')).toBe('campo');
    expect(slugDaAjuda('/rebanho/compras')).toBe('compras');
    expect(slugDaAjuda('/rebanho/romaneios')).toBe('vendas');
    expect(slugDaAjuda('/painel')).toBe('inicio');
  });
});
