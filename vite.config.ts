import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'

// base './' so the built app also opens correctly from a plain file path.
export default defineConfig({ plugins: [react()], base: './' })
