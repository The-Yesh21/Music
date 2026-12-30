import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { registerSW } from 'virtual:pwa-register'
import './index.css'
import App from './App.jsx'
import ErrorBoundary from './ErrorBoundary'

registerSW({ immediate: true })

// Signal splash loader that React is hydrating
if (window.__ECHOTUBE_SPLASH__) {
  window.__ECHOTUBE_SPLASH__.setProgress(60, 'Hydrating React…');
}

createRoot(document.getElementById('root')).render(
  <StrictMode>
    <ErrorBoundary>
      <App />
    </ErrorBoundary>
  </StrictMode>,
)

// Signal splash loader that app is ready (after paint)
requestAnimationFrame(() => {
  requestAnimationFrame(() => {
    window.dispatchEvent(new Event('echotube:ready'));
  });
});