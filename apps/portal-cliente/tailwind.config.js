export default {content: [
  './index.html',
  './src/**/*.{js,ts,jsx,tsx}'
],
  theme: {
    extend: {
      fontFamily: {
        sans: ['Inter', 'ui-sans-serif', 'system-ui', 'sans-serif'],
      },
      colors: {
        ink: {
          DEFAULT: '#152B45',
          900: '#0E1F33',
          800: '#152B45',
          700: '#1E3A5C',
          600: '#2A4C74',
        },
        slateux: {
          50: '#F4F7FA',
          100: '#EFF1F5',
          200: '#E2E6EC',
          300: '#CBD2DC',
          400: '#98A3B2',
          500: '#6B7787',
          600: '#4A5565',
        },
        brass: {
          50: '#FBF6EC',
          100: '#F3E7CC',
          400: '#D9B168',
          500: '#C39A47',
          600: '#A67F34',
        },
        danger: {
          50: '#FEF2F2',
          200: '#FBD5D5',
          500: '#D64545',
          600: '#B82F38',
          700: '#A32424',
        },
        success: {
          50: '#F0F8F3',
          200: '#CBE5D5',
          500: '#2F8F5B',
          700: '#20653F',
        },
        warn: {
          50: '#FEF7EC',
          200: '#F8E2BE',
          500: '#C1811A',
          600: '#A56A13',
          700: '#8F5E10',
        },
      },
      borderRadius: {
        card: '14px',
        field: '10px',
      },
      boxShadow: {
        card: '0 1px 2px rgba(14, 26, 43, 0.04), 0 12px 32px -12px rgba(14, 26, 43, 0.14)',
        field: '0 1px 2px rgba(14, 26, 43, 0.05)',
      },
    },
  },
  plugins: [],
}
