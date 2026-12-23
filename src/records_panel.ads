--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
--  The records: the best lap at every circuit in every car, and how far the
--  career has come.  Opened from the menu, laid over the window.

with Gtk.Overlay;

package Records_Panel is

   type Closer is access procedure;

   procedure Build (Over : not null access Gtk.Overlay.Gtk_Overlay_Record'Class;
                    On_Close : Closer);
   --  On_Close brings the menu back

   procedure Hide_At_Start;
   --  Once everything has been shown

   procedure Open;
   procedure Close;
   function Is_Open return Boolean;

end Records_Panel;
