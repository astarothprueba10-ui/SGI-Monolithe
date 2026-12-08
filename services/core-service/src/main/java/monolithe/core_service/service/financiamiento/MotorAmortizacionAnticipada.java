package monolithe.core_service.service.financiamiento;

import java.math.BigDecimal;
import java.math.MathContext;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/** Motor puro: recibe capital neto conciliado y fechas contractuales; no imputa pagos. */
public final class MotorAmortizacionAnticipada {
    private static final BigDecimal CERO = new BigDecimal("0.00");
    private static final BigDecimal CENTIMO = new BigDecimal("0.01");
    private static final MathContext PRECISION = MathContext.DECIMAL128;
    private static final int MAX_CUOTAS = 36;

    public enum Modalidad { REDUCIR_PLAZO, REDUCIR_CUOTA, LIQUIDACION_TOTAL }

    /** Tasa periódica como fracción, por ejemplo 10/1200 para 10% nominal anual. */
    public record Tasa(BigDecimal numerador, BigDecimal denominador) {
        public Tasa {
            if (numerador == null || denominador == null || numerador.signum() < 0
                    || denominador.signum() <= 0) {
                throw new IllegalArgumentException("Tasa periódica inválida");
            }
        }
        BigDecimal interes(BigDecimal saldo) {
            return saldo.multiply(numerador).divide(denominador, 2, RoundingMode.HALF_UP);
        }
        BigDecimal factor() {
            return BigDecimal.ONE.add(numerador.divide(denominador, PRECISION), PRECISION);
        }
    }

    public record Solicitud(BigDecimal capitalPendiente, BigDecimal abonoCapital,
            Tasa tasa, BigDecimal cuotaReferencia, List<LocalDate> vencimientos, Modalidad modalidad) {
        public Solicitud {
            capitalPendiente = dineroPositivo(capitalPendiente);
            abonoCapital = dineroPositivo(abonoCapital);
            cuotaReferencia = dineroPositivo(cuotaReferencia);
            Objects.requireNonNull(tasa, "tasa");
            Objects.requireNonNull(modalidad, "modalidad");
            vencimientos = List.copyOf(vencimientos);
            validarVencimientos(vencimientos);
            validarAbono(capitalPendiente, abonoCapital, modalidad);
        }
    }

    public record Cuota(int numero, LocalDate vencimiento, BigDecimal capital,
            BigDecimal interes, BigDecimal importe, BigDecimal saldo) { }

    public record Resultado(BigDecimal capitalAnterior, BigDecimal capitalAmortizado,
            BigDecimal capitalPendiente, BigDecimal cuotaReferencia, BigDecimal interesesFuturos,
            BigDecimal totalFuturo, List<Cuota> cuotas) {
        public Resultado { cuotas = List.copyOf(cuotas); }
    }

    public Resultado simular(Solicitud solicitud) {
        BigDecimal saldo = solicitud.capitalPendiente().subtract(solicitud.abonoCapital());
        if (saldo.signum() == 0) {
            return resultado(solicitud, saldo, CERO, List.of());
        }
        BigDecimal base = solicitud.modalidad() == Modalidad.REDUCIR_CUOTA
                ? cuotaFrancesa(saldo, solicitud.tasa(), solicitud.vencimientos().size())
                : solicitud.cuotaReferencia();
        return resultado(solicitud, saldo, base, generar(solicitud, saldo, base));
    }

    private static BigDecimal dineroPositivo(BigDecimal valor) {
        if (valor == null || valor.signum() <= 0) {
            throw new IllegalArgumentException("Importe debe ser positivo");
        }
        try { return valor.setScale(2, RoundingMode.UNNECESSARY); }
        catch (ArithmeticException e) { throw new IllegalArgumentException("Importe con más de dos decimales", e); }
    }

    private static void validarVencimientos(List<LocalDate> fechas) {
        if (fechas.isEmpty() || fechas.size() > MAX_CUOTAS) {
            throw new IllegalArgumentException("Se requieren de 1 a 36 vencimientos");
        }
        for (int i = 1; i < fechas.size(); i++) {
            if (!fechas.get(i).isAfter(fechas.get(i - 1))) {
                throw new IllegalArgumentException("Vencimientos no están en orden estricto");
            }
        }
    }

    private static void validarAbono(BigDecimal saldo, BigDecimal abono, Modalidad modalidad) {
        int comparacion = abono.compareTo(saldo);
        if (comparacion > 0 || (comparacion == 0) != (modalidad == Modalidad.LIQUIDACION_TOTAL)) {
            throw new IllegalArgumentException("El abono no corresponde a la modalidad o excede el capital");
        }
    }

    private static BigDecimal cuotaFrancesa(BigDecimal saldo, Tasa tasa, int periodos) {
        BigDecimal descuento = BigDecimal.ONE;
        BigDecimal suma = BigDecimal.ZERO;
        BigDecimal factor = tasa.factor();
        for (int i = 0; i < periodos; i++) {
            descuento = descuento.divide(factor, PRECISION);
            suma = suma.add(descuento, PRECISION);
        }
        return saldo.divide(suma, 2, RoundingMode.HALF_UP);
    }

    private static List<Cuota> generar(Solicitud s, BigDecimal saldo, BigDecimal base) {
        List<Cuota> cuotas = new ArrayList<>();
        int total = s.vencimientos().size();
        for (int i = 0; i < total && saldo.signum() > 0; i++) {
            BigDecimal interes = s.tasa().interes(saldo);
            BigDecimal capital = capitalCuota(s, saldo, base, interes, total - i - 1);
            saldo = saldo.subtract(capital);
            cuotas.add(new Cuota(i + 1, s.vencimientos().get(i), capital, interes,
                    capital.add(interes), saldo));
        }
        if (saldo.signum() != 0) throw new IllegalArgumentException("Cuota insuficiente para el plazo contratado");
        return cuotas;
    }

    private static BigDecimal capitalCuota(Solicitud s, BigDecimal saldo, BigDecimal base,
            BigDecimal interes, int restantes) {
        BigDecimal ordinario = base.subtract(interes);
        if (restantes == 0) return capitalFinal(s, saldo, base, interes);
        if (s.modalidad() == Modalidad.REDUCIR_PLAZO && saldo.compareTo(ordinario) <= 0) return saldo;
        BigDecimal maximo = s.modalidad() == Modalidad.REDUCIR_CUOTA
                ? saldo.subtract(CENTIMO.multiply(BigDecimal.valueOf(restantes))) : saldo;
        BigDecimal capital = ordinario.min(maximo);
        if (capital.signum() <= 0) {
            throw new IllegalArgumentException("Cuota no amortiza capital o saldo insuficiente para el plazo");
        }
        return capital;
    }

    private static BigDecimal capitalFinal(Solicitud s, BigDecimal saldo, BigDecimal base, BigDecimal interes) {
        BigDecimal tolerancia = CENTIMO.multiply(BigDecimal.valueOf(s.vencimientos().size()));
        if (s.modalidad() == Modalidad.REDUCIR_PLAZO
                && saldo.add(interes).compareTo(base.add(tolerancia)) > 0) {
            throw new IllegalArgumentException("Cuota insuficiente para el plazo contratado");
        }
        return saldo;
    }

    private static Resultado resultado(Solicitud s, BigDecimal saldo, BigDecimal base, List<Cuota> cuotas) {
        BigDecimal intereses = cuotas.stream().map(Cuota::interes).reduce(CERO, BigDecimal::add);
        return new Resultado(s.capitalPendiente(), s.abonoCapital(), saldo, base, intereses,
                saldo.add(intereses), cuotas);
    }
}
