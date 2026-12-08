package monolithe.core_service.service.financiamiento;

import org.junit.jupiter.api.Test;

class MotorAmortizacionAnticipadaTest {
    @Test void reducePlazo() { MotorAmortizacionAnticipadaCasos.reducirPlazo(); }
    @Test void reduceCuota() { MotorAmortizacionAnticipadaCasos.reducirCuota(); }
    @Test void tasaCero() { MotorAmortizacionAnticipadaCasos.tasaCero(); }
    @Test void liquidaCapital() { MotorAmortizacionAnticipadaCasos.liquidacion(); }
    @Test void tasaContractual() { MotorAmortizacionAnticipadaCasos.tasaContractualDistinta(); }
    @Test void rechazaInvalidos() { MotorAmortizacionAnticipadaCasos.invalidos(); }
    @Test void anticiposConsecutivos() { MotorAmortizacionAnticipadaCasos.anticiposConsecutivos(); }
    @Test void fechasYRedondeo() { MotorAmortizacionAnticipadaCasos.fechasYRedondeo(); }
}
