package chat.fluffy.fluffychat.widgets

import kotlin.random.Random

/**
 * Die letzten Würfe mit einem Würfel, neuester zuerst. Mehrere, damit man auch
 * zweimal dieselbe Zahl als neuen Wurf erkennt.
 */
data class HomeWidgetDice(val sides: Int, val rolls: List<Int> = emptyList()) {

    fun roll(random: Random = Random) =
        copy(rolls = (listOf(random.nextInt(1, sides + 1)) + rolls).take(KEPT))

    /** Beim W20 zählen die höchste und die niedrigste Zahl besonders. */
    val isCritical get() = sides == 20 && rolls.firstOrNull() == 20
    val isFumble get() = sides == 20 && rolls.firstOrNull() == 1

    fun encode() = "$sides:${rolls.joinToString(",")}"

    companion object {
        val SIDES = listOf(4, 6, 8, 10, 12, 20, 100)
        const val DEFAULT = 20
        private const val KEPT = 4

        /** Würfe mit einem anderen Würfel als [sides] zählen nicht mehr. */
        fun decode(text: String?, sides: Int): HomeWidgetDice {
            val (die, rolls) = text?.split(":")?.takeIf { it.size == 2 }
                ?: return HomeWidgetDice(sides)
            if (die != sides.toString()) return HomeWidgetDice(sides)
            return HomeWidgetDice(sides, rolls.split(",").mapNotNull { it.toIntOrNull() })
        }
    }
}
