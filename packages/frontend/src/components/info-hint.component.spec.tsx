import { act, fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';

import { InfoHint } from './info-hint.component';

const TEXT = 'Approved by both stages. It is applied when the data engineer\'s build is connected.';

function renderHint() {
  render(
    <>
      <InfoHint label="More information">{TEXT}</InfoHint>
      <button type="button">Elsewhere</button>
    </>
  );
  return screen.getByRole('button', { name: 'More information' });
}

describe('InfoHint', () => {
  it('is a button named by its label, with the text as its description, and shows nothing until asked', () => {
    const icon = renderHint();
    expect(icon).toHaveAccessibleDescription(TEXT);
    expect(screen.queryByRole('tooltip')).toBeNull();
    expect(screen.getByRole('tooltip', { hidden: true })).toHaveTextContent(TEXT);
  });

  it('opens on hover and closes when the pointer leaves', () => {
    const icon = renderHint();
    fireEvent.mouseEnter(icon);
    expect(screen.getByRole('tooltip')).toHaveTextContent(TEXT);
    fireEvent.mouseLeave(icon);
    expect(screen.queryByRole('tooltip')).toBeNull();
  });

  it('stays open while the pointer is on the popover itself', () => {
    const icon = renderHint();
    fireEvent.mouseEnter(icon);
    const tip = screen.getByRole('tooltip');
    // moving from the icon onto the text is a move inside the wrapper: the pointer has not left it
    fireEvent.mouseOut(icon, { relatedTarget: tip });
    expect(screen.getByRole('tooltip')).toBeVisible();
    // leaving the text for the page does close it
    fireEvent.mouseOut(tip, { relatedTarget: document.body });
    expect(screen.queryByRole('tooltip')).toBeNull();
  });

  it('opens on keyboard focus and closes on blur', () => {
    const icon = renderHint();
    act(() => icon.focus());
    expect(screen.getByRole('tooltip')).toHaveTextContent(TEXT);
    act(() => screen.getByRole('button', { name: 'Elsewhere' }).focus());
    expect(screen.queryByRole('tooltip')).toBeNull();
  });

  it('closes on Escape', () => {
    const icon = renderHint();
    act(() => icon.focus());
    expect(screen.getByRole('tooltip')).toBeInTheDocument();
    fireEvent.keyDown(document, { key: 'Escape' });
    expect(screen.queryByRole('tooltip')).toBeNull();
  });

  it('opens on a tap, for a screen without a hover', () => {
    const icon = renderHint();
    fireEvent.click(icon);
    expect(screen.getByRole('tooltip')).toHaveTextContent(TEXT);
  });

  it('closes on a click elsewhere', () => {
    const icon = renderHint();
    fireEvent.click(icon);
    fireEvent.mouseDown(screen.getByRole('tooltip'));
    expect(screen.getByRole('tooltip')).toBeVisible();
    fireEvent.mouseDown(screen.getByRole('button', { name: 'Elsewhere' }));
    expect(screen.queryByRole('tooltip')).toBeNull();
  });

  it('is grey by default and tinted like a warning when asked', () => {
    const { rerender } = render(<InfoHint label="More information">{TEXT}</InfoHint>);
    expect(screen.getByRole('button', { name: 'More information' })).toHaveClass('text-muted-foreground');
    rerender(
      <InfoHint label="More information" tone="warning">
        {TEXT}
      </InfoHint>
    );
    const icon = screen.getByRole('button', { name: 'More information' });
    expect(icon).toHaveClass('bg-warning', 'border-warning-border', 'text-warning-foreground');
    expect(icon).not.toHaveClass('text-muted-foreground');
  });

  it('holds paragraphs with their own classes untouched', () => {
    render(
      <InfoHint label="More information">
        <p className="text-300 text-muted-foreground" id="reason">
          <span className="font-medium text-foreground">Approve is off:</span> a reason
        </p>
      </InfoHint>
    );
    const paragraph = document.getElementById('reason') as HTMLElement;
    expect(paragraph).toHaveClass('text-300', 'text-muted-foreground');
    expect(screen.getByRole('button', { name: 'More information' })).toHaveAccessibleDescription('Approve is off: a reason');
  });

  describe('attention', () => {
    const hint = (attention: boolean) => (
      <>
        <InfoHint label="More information" attention={attention}>
          {TEXT}
        </InfoHint>
        <button type="button">Elsewhere</button>
      </>
    );

    it('opens the popover by itself when it turns on, and not before', () => {
      const { rerender } = render(hint(false));
      expect(screen.queryByRole('tooltip')).toBeNull();
      rerender(hint(true));
      expect(screen.getByRole('tooltip')).toHaveTextContent(TEXT);
    });

    it('lets the person close it, and does not open it again until it has turned off and on', () => {
      const { rerender } = render(hint(true));
      expect(screen.getByRole('tooltip')).toBeVisible();
      fireEvent.keyDown(document, { key: 'Escape' });
      expect(screen.queryByRole('tooltip')).toBeNull();
      rerender(hint(true));
      expect(screen.queryByRole('tooltip')).toBeNull();
      rerender(hint(false));
      rerender(hint(true));
      expect(screen.getByRole('tooltip')).toBeVisible();
    });

    it('closes on a click elsewhere, as nothing has the pointer or the focus', () => {
      render(hint(true));
      fireEvent.mouseDown(screen.getByRole('button', { name: 'Elsewhere' }));
      expect(screen.queryByRole('tooltip')).toBeNull();
    });
  });

  it('moves left by what runs past the right edge of the window, and stays put when it fits', () => {
    const edge = window.innerWidth - 16;
    const rect = vi.spyOn(HTMLElement.prototype, 'getBoundingClientRect');
    try {
      rect.mockReturnValue({ right: edge + 40 } as DOMRect);
      const icon = renderHint();
      fireEvent.click(icon);
      expect(screen.getByRole('tooltip').style.translate).toBe('-40px 0');
      fireEvent.mouseLeave(icon);
      rect.mockReturnValue({ right: edge - 40 } as DOMRect);
      fireEvent.click(icon);
      expect(screen.getByRole('tooltip').style.translate).toBe('');
    } finally {
      rect.mockRestore();
    }
  });
});
