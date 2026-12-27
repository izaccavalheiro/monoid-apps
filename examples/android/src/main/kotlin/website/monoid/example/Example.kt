package website.monoid.example

import android.app.Activity
import android.app.Application
import android.content.Intent
import android.os.Bundle
import android.widget.Button
import android.widget.LinearLayout
import website.monoid.Monoid

private const val KEY = "mnd_app_00000000000000000000000000000000"

class ExampleApp : Application() {
    override fun onCreate() {
        super.onCreate()
        Monoid.start(this, KEY, Monoid.Options().apply {
            debug = true
            // A server on the computer that runs the emulator. Leave this out in your app.
            endpoint = "http://10.0.2.2:8787"
        })
    }
}

class MainActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            fitsSystemWindows = true
            button("Pricing") { startActivity(Intent(context, PricingActivity::class.java)) }
            button("Buy") { Monoid.event("purchase", 9.9) }
            button("Allow analytics") { Monoid.setEnabled(true) }
            button("Stop analytics") { Monoid.setEnabled(false) }
        })
    }

    override fun onResume() {
        super.onResume()
        Monoid.screen("Home")
    }

    private fun LinearLayout.button(label: String, action: () -> Unit) = addView(Button(context).apply {
        text = label
        setOnClickListener { action() }
    })
}

class PricingActivity : Activity() {
    override fun onResume() {
        super.onResume()
        Monoid.screen("Pricing")
    }
}
