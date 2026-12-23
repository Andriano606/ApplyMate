import { Controller } from '@hotwired/stimulus';
import { turboFetch } from '../util/turbo_fetch';

export default class extends Controller {
  static values = {
    url: String,
    history: Boolean,
    method: { type: String, default: 'get' },
  };

  declare hasUrlValue: boolean;
  declare urlValue: string;
  declare historyValue: boolean;
  declare methodValue: string;
  #formGetAction!: string;
  #activeRequest: AbortController | null = null;

  connect() {
    // A page Turbo restores from its snapshot may have been copied mid-update
    this.#markIdle(this.element.closest('turbo-frame'));

    this.element.addEventListener('turbo:submit-start', () =>
      this.#handleSubmitStart(),
    );
    this.element.addEventListener('turbo:submit-end', (event) =>
      this.#handleSubmitEnd(event),
    );

    if (this.hasUrlValue) {
      this.#formGetAction = this.urlValue;
    } else {
      let form = this.element as HTMLFormElement;
      let method =
        (form.querySelector('input[name="_method"]') as HTMLInputElement)
          ?.value || form.method;
      this.#formGetAction =
        method == 'post' ? `${form.action}/new` : `${form.action}/edit`;
    }
  }

  disconnect() {
    // Cancel any outstanding update request
    this.#activeRequest?.abort();
    this.#activeRequest = null;
  }

  async update(event: Event) {
    let target:
      | HTMLButtonElement
      | HTMLInputElement
      | HTMLTextAreaElement
      | HTMLSelectElement;

    if (event.target instanceof HTMLButtonElement) {
      target = event.target;
      event.preventDefault();
    } else if (
      event.target instanceof HTMLInputElement ||
      event.target instanceof HTMLTextAreaElement ||
      event.target instanceof HTMLSelectElement
    ) {
      target = event.target;
    } else {
      event.preventDefault();
      // When we click a button which contains another element such as an SVG, the target will be the child element
      if (event.type == 'click') {
        const closestBtn = (event.target as Element).closest('button');
        if (closestBtn == null) {
          console.error(
            'Target must be input or button, got click on non-button',
          );
          console.error(event);
          return;
        }
        target = closestBtn;
      } else {
        console.error('Target must be input or button', event.target);
        console.error(event);
        return;
      }
    }

    if (!target.validity.valid) return;

    // Cancel any existing update request before starting a new one
    this.#activeRequest?.abort();

    const form = target.form as HTMLFormElement;
    const formData = new FormData(form);

    // Add the last changed field
    formData.set('action_initiator_name', target.name);
    formData.delete('_method');

    // Collect names of inputs marked data-turbo-form-exclude — omit from GET params
    const excludedNames = new Set<string>();
    form
      .querySelectorAll<HTMLElement>('[data-turbo-form-exclude]')
      .forEach((el) => {
        const name = (el as HTMLInputElement).name;
        if (name) excludedNames.add(name);
      });

    // Parse existing URL to extract base path and existing query parameters
    const [basePath, existingQuery] = this.#formGetAction.split('?');
    const params = new URLSearchParams(existingQuery || '');

    // Remove any existing params that are overridden by form data, then append all
    // form values. Using append (not set) preserves multi-value fields like material_ids[].
    const formKeys = new Set<string>();
    formData.forEach((value, key) => {
      if (!(value instanceof File) && !excludedNames.has(key))
        formKeys.add(key);
    });
    formKeys.forEach((key) => params.delete(key));

    // Add form data to params (will override existing params with same key)
    formData.forEach((value, key) => {
      if (value instanceof File || excludedNames.has(key)) {
        // Files can't be serialized; excluded inputs are intentionally omitted from the GET request.
      } else {
        params.append(key, value.toString());
      }
    });

    // A form too big for a URL opts into POST: the same params, sent in the body.
    const post = this.methodValue === 'post';
    const url = post ? basePath : `${basePath}?${params.toString()}`;

    const request = new AbortController();
    this.#activeRequest = request;

    // The same mark Turbo puts on a frame it is loading itself, so one CSS rule
    // (group-aria-busy) shows the loading state for links and for live forms.
    const turboFrame = form.closest('turbo-frame') as Element;
    turboFrame?.setAttribute('aria-busy', 'true');

    try {
      const response = await turboFetch(url, turboFrame, {
        signal: request.signal,
        ...(post && { method: 'POST', body: params }),
      });
      // Keep the address bar reproducing the rendered state (opt-in), so a hard
      // reload or a turbo refresh after a save re-renders exactly this state.
      // A posted form has no address of its own — the server names it in Content-Location.
      const address = post ? response?.headers.get('Content-Location') : url;
      if (response && address && this.historyValue) {
        window.history.replaceState(window.history.state, '', address);
      }
    } catch (error) {
      // Don't log errors for aborted requests
      if (error instanceof Error && error.name !== 'AbortError') {
        console.error('Form update failed:', error);
      }
    } finally {
      // A request aborted by a newer one leaves the frame and the controller to it
      if (this.#activeRequest === request || this.#activeRequest === null) {
        this.#activeRequest = null;
        this.#markIdle(turboFrame);
      }
    }
  }

  // While Turbo loads the frame itself (it sets `busy` too), aria-busy is Turbo's to remove
  #markIdle(turboFrame: Element | null) {
    if (!turboFrame?.hasAttribute('busy')) {
      turboFrame?.removeAttribute('aria-busy');
    }
  }

  #handleSubmitStart() {
    // Cancel any outstanding update request
    this.#activeRequest?.abort();
    this.#activeRequest = null;

    this.#toggleSubmitButton(false);
  }

  #handleSubmitEnd(event: any) {
    if (event.detail.success && event.detail.formSubmission.result.success) {
      this.#toggleSubmitButton(false);
    } else {
      this.#toggleSubmitButton(true);
    }
  }

  #toggleSubmitButton(enable: boolean) {
    document
      .querySelectorAll(`[form="${this.element.id}"][type="submit"]`)
      .forEach((btn) => {
        const button = btn as HTMLButtonElement;
        if (enable) {
          button.disabled = false;
          button.style.opacity = '';
        } else {
          button.disabled = true;
          button.style.opacity = '1';
        }
      });
  }
}
