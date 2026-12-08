package monolithe.core_service.service.financiamiento;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.List;
import java.util.stream.IntStream;
import static monolithe.core_service.service.financiamiento.MotorAmortizacionAnticipada.Modalidad.*;
import static monolithe.core_service.service.financiamiento.MotorAmortizacionAnticipada.*;

/** Casos ejecutables con Java 21, también invocados por JUnit. */
final class MotorAmortizacionAnticipadaCasos {
    private static final MotorAmortizacionAnticipada MOTOR = new MotorAmortizacionAnticipada();
    private static final Tasa TASA = new Tasa(b("10"), b("1200"));
    private static final Tasa SIN_INTERES = new Tasa(b("0"), b("1"));
    private static final LocalDate INICIO = LocalDate.of(2027, 1, 31);

    static void reducirPlazo() {
        Resultado r = caso(REDUCIR_PLAZO);
        igual("16416.73", r.capitalPendiente());
        igual("2197.90", r.cuotaReferencia());
        igual("605.43", r.interesesFuturos());
        verificar(r.cuotas().size() == 8, "plazo de ocho cuotas");
        invariantes(r);
    }

    static void reducirCuota() {
        Resultado r = caso(REDUCIR_CUOTA);
        igual("1568.08", r.cuotaReferencia());
        igual("832.20", r.interesesFuturos());
        verificar(r.cuotas().size() == 11, "mantener once cuotas");
        verificar(r.cuotas().getLast().vencimiento().equals(fechas(11).getLast()), "fecha final original");
        verificar(r.cuotas().getLast().importe().compareTo(r.cuotaReferencia()) != 0, "ajuste final");
        invariantes(r);
    }

    static void tasaCero() {
        Resultado r = simular("1000", "100", SIN_INTERES, "250", 4, REDUCIR_CUOTA);
        igual("225.00", r.cuotaReferencia());
        igual("0.00", r.interesesFuturos());
        verificar(r.cuotas().size() == 4, "cuatro cuotas");
        invariantes(r);
    }

    static void liquidacion() {
        Resultado r = simular("1000", "1000", TASA, "250", 4, LIQUIDACION_TOTAL);
        igual("0.00", r.capitalPendiente());
        igual("0.00", r.totalFuturo());
        verificar(r.cuotas().isEmpty(), "liquidación sin cuotas");
        invariantes(r);
    }

    static void tasaContractualDistinta() {
        Resultado r = simular("1100", "100", new Tasa(b("2"), b("100")), "300", 4, REDUCIR_CUOTA);
        igual("20.00", r.cuotas().getFirst().interes());
        invariantes(r);
    }

    static void invalidos() {
        rechazar(() -> simular("100", "101", TASA, "50", 2, REDUCIR_PLAZO));
        rechazar(() -> simular("100", "100", TASA, "50", 2, REDUCIR_CUOTA));
        rechazar(() -> simular("100", "99", TASA, "50", 2, LIQUIDACION_TOTAL));
        rechazar(() -> simular("100", "1.001", TASA, "50", 2, REDUCIR_CUOTA));
        rechazar(() -> simular("100", "0", TASA, "50", 2, REDUCIR_CUOTA));
        rechazar(() -> simular("100", "1", TASA, "1", 2, REDUCIR_PLAZO));
        rechazar(() -> simular("100", "99.99", SIN_INTERES, "50", 2, REDUCIR_CUOTA));
        rechazar(() -> new Tasa(b("1"), b("0")));
        rechazar(() -> new Tasa(b("-1"), b("100")));
        rechazar(() -> new Solicitud(b("100"), b("1"), TASA, b("50"), List.of(INICIO, INICIO), REDUCIR_CUOTA));
        rechazar(() -> simular("100", "1", TASA, "50", 37, REDUCIR_CUOTA));
    }

    static void anticiposConsecutivos() {
        Resultado primero = caso(REDUCIR_PLAZO);
        Resultado segundo = MOTOR.simular(new Solicitud(primero.capitalPendiente(), b("1000"), TASA,
                primero.cuotaReferencia(), primero.cuotas().stream().map(Cuota::vencimiento).toList(), REDUCIR_PLAZO));
        igual("15416.73", segundo.capitalPendiente());
        verificar(segundo.interesesFuturos().compareTo(primero.interesesFuturos()) < 0, "segundo ahorro");
        invariantes(segundo);
    }

    static void fechasYRedondeo() {
        Resultado r = simular("100", "1", SIN_INTERES, "25", 4, REDUCIR_PLAZO);
        igual("24.00", r.cuotas().getLast().importe());
        verificar(r.cuotas().get(1).vencimiento().equals(LocalDate.of(2027, 2, 28)), "fin de febrero");
        verificar(r.cuotas().get(2).vencimiento().equals(LocalDate.of(2027, 3, 31)), "fin de marzo");
        invariantes(r);
    }

    private static Resultado caso(Modalidad m) { return simular("23010.43", "6593.70", TASA, "2197.90", 11, m); }
    private static Resultado simular(String saldo, String abono, Tasa tasa, String cuota, int n, Modalidad m) {
        return MOTOR.simular(new Solicitud(b(saldo), b(abono), tasa, b(cuota), fechas(n), m));
    }
    private static List<LocalDate> fechas(int n) { return IntStream.range(0, n).mapToObj(INICIO::plusMonths).toList(); }
    private static BigDecimal b(String v) { return new BigDecimal(v); }
    private static void igual(String esperado, BigDecimal valor) { verificar(b(esperado).compareTo(valor) == 0, esperado + " != " + valor); }
    private static void verificar(boolean condicion, String mensaje) { if (!condicion) throw new AssertionError(mensaje); }
    private static void rechazar(Runnable accion) {
        try { accion.run(); } catch (IllegalArgumentException esperado) { return; }
        throw new AssertionError("Se esperaba IllegalArgumentException");
    }
    private static void invariantes(Resultado r) {
        BigDecimal saldo = r.capitalPendiente();
        BigDecimal interes = b("0");
        for (Cuota c : r.cuotas()) {
            verificar(c.capital().signum() > 0 && c.interes().signum() >= 0, "componentes positivos");
            saldo = saldo.subtract(c.capital());
            interes = interes.add(c.interes());
            verificar(saldo.signum() >= 0 && saldo.compareTo(c.saldo()) == 0, "saldo por cuota");
            verificar(c.capital().add(c.interes()).compareTo(c.importe()) == 0, "importe por cuota");
        }
        igual("0", saldo);
        verificar(interes.compareTo(r.interesesFuturos()) == 0, "interés total");
        verificar(r.capitalPendiente().add(interes).compareTo(r.totalFuturo()) == 0, "total futuro");
    }
    public static void main(String[] args) {
        reducirPlazo(); reducirCuota(); tasaCero(); liquidacion(); tasaContractualDistinta();
        invalidos(); anticiposConsecutivos(); fechasYRedondeo();
        System.out.println("8 grupos de pruebas aprobados");
    }
}
