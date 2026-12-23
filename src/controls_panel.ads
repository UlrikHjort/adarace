--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
--  Choosing the keys, the buttons and how the steering answers: click one,
--  then press what it should be.  Opened from the menu, laid over the window.

with Gtk.Overlay;
with Wheel;

package Controls_Panel is

   type Closer is access procedure;

   procedure Build (Over : not null access Gtk.Overlay.Gtk_Overlay_Record'Class;
                    On_Close : Closer);
   --  On_Close keeps the choices and brings the menu back

   procedure Hide_At_Start;
   --  Once everything has been shown

   procedure Open;
   procedure Close;
   function Is_Open return Boolean;

   function Waiting return Boolean;
   --  For a key or a button to be pressed

   procedure Take_Key (Key : Natural);
   procedure Take_Button (B : Wheel.Button);
   --  What was pressed while the panel is open

end Controls_Panel;
